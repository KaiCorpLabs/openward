//! Bounded, measured calibration shared by every platform. Memory first, then
//! passes (RFC 9106 §4): at the same wait, memory is what costs an attacker.
use super::{Error, KdfParams, MAX_WORK_KIB, MIN_MEMORY_KIB};
use std::time::{Duration, Instant};

const MIN: Duration = Duration::from_millis(500);
const TARGET: Duration = Duration::from_millis(750);
const MAX: Duration = Duration::from_secs(1);
const MAX_PROBES: usize = 12;
/// The most a new password asks for. A phone closes apps to make room.
const TOP_MEMORY_KIB: u32 = if cfg!(any(target_os = "android", target_os = "ios")) {
    128 * 1024
} else {
    256 * 1024
};

/// Run on a Rust worker at setup. Takes the most memory whose single pass
/// fits in a second, then the passes that land in 500–1000 ms. Every
/// configuration it returns has been measured. A machine outside the resource
/// policy (or unstable timing) gets the best it measured in at most 12
/// probes, never under the 64 MiB floor.
pub fn calibrate() -> Result<(KdfParams, Duration), Error> {
    calibrate_with(TOP_MEMORY_KIB, |params| {
        let start = Instant::now();
        drop(params.derive(b"openward calibration probe", &[0; 16])?);
        Ok(start.elapsed())
    })
}

impl KdfParams {
    /// Whether this machine could do better than these, going by what an
    /// unlock with them has just taken: they were measured on a busy day, on
    /// an older machine, or by a version that put passes before memory.
    pub fn outgrown(self, elapsed: Duration) -> bool {
        self.outgrown_under(TOP_MEMORY_KIB, elapsed)
    }
    fn outgrown_under(self, top: u32, elapsed: Duration) -> bool {
        if self.memory_kib < top {
            // One pass over twice the memory would fit.
            elapsed / self.passes * 2 <= MAX
        } else {
            elapsed < MIN && self.passes < most_passes(self.memory_kib)
        }
    }
    /// Worth sealing again for. Never less memory in exchange for passes.
    pub fn stronger_than(self, other: Self) -> bool {
        (self.memory_kib, self.passes) > (other.memory_kib, other.passes)
    }
}
fn most_passes(memory_kib: u32) -> u32 {
    16.min(MAX_WORK_KIB / memory_kib)
}
/// The passes to try next, if `passes` took `elapsed` over some memory and
/// this one is `scale` times that.
fn aim(passes: u32, elapsed: Duration, scale: u32) -> u32 {
    let one = elapsed.as_nanos().max(1) * u128::from(scale);
    u32::try_from(u128::from(passes) * TARGET.as_nanos() / one).unwrap_or(u32::MAX)
}

fn calibrate_with(
    top: u32,
    mut measure: impl FnMut(KdfParams) -> Result<Duration, Error>,
) -> Result<(KdfParams, Duration), Error> {
    let floor = KdfParams::new(MIN_MEMORY_KIB, 1)?;
    // If not even the floor can be derived, there is nothing to fall back to.
    let mut first = measure(floor)?;
    let mut probes = 1;
    // Load only ever adds time, so a probe that fits is real, and one that
    // rules something out for being slow is made twice.
    if first * (top / MIN_MEMORY_KIB) > MAX {
        first = first.min(measure(floor)?);
        probes += 1;
    }
    let mut best = (floor, first);
    // A second is never exceeded for memory's sake; then more memory wins,
    // and then what comes closest to the target.
    let better = |a: (KdfParams, Duration), b: (KdfParams, Duration)| {
        let key = |(p, t): (KdfParams, Duration)| {
            (
                t <= MAX,
                p.memory_kib,
                std::cmp::Reverse(t.abs_diff(TARGET)),
            )
        };
        key(a) >= key(b)
    };
    let mut memory = top;
    while memory > MIN_MEMORY_KIB && first * (memory / MIN_MEMORY_KIB) > MAX {
        memory /= 2;
    }
    loop {
        let mut lower = 1;
        let mut upper = most_passes(memory);
        let mut passes = aim(1, first, memory / MIN_MEMORY_KIB);
        if memory == MIN_MEMORY_KIB {
            // This one has been measured.
            if first >= MIN {
                return Ok(best);
            }
            lower = 2;
        }
        let mut fits = true;
        while lower <= upper && probes < MAX_PROBES {
            let params = KdfParams::new(memory, passes.clamp(lower, upper))?;
            probes += 1;
            let measured = match measure(params) {
                Ok(slow) if slow > MAX && probes < MAX_PROBES => {
                    probes += 1;
                    measure(params).map(|again| again.min(slow))
                }
                measured => measured,
            };
            let elapsed = match measured {
                Ok(elapsed) => elapsed,
                // It cannot be reserved here, and less already could.
                Err(Error::Memory) => {
                    fits = false;
                    break;
                }
                Err(e) => return Err(e),
            };
            if better((params, elapsed), best) {
                best = (params, elapsed);
            }
            if (MIN..=MAX).contains(&elapsed) {
                return Ok((params, elapsed));
            }
            // Strictly shrinking bounds: it ends, whatever the timing noise.
            if elapsed < MIN {
                lower = params.passes + 1;
            } else {
                upper = params.passes - 1;
                fits = upper > 0;
            }
            passes = aim(params.passes, elapsed, 1);
        }
        if fits || memory == MIN_MEMORY_KIB || probes >= MAX_PROBES {
            return Ok(best);
        }
        memory /= 2;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DESKTOP: u32 = 256 * 1024;
    const PHONE: u32 = 128 * 1024;

    /// The probes it made (memory, passes), and what it settled on.
    type Run = (Vec<(u32, u32)>, Result<(KdfParams, Duration), Error>);
    /// A machine where a pass over 64 MiB takes this long.
    fn run(top: u32, pass: Duration) -> Run {
        let mut probes = Vec::new();
        let out = calibrate_with(top, |p| {
            probes.push((p.memory_kib() / 1024, p.passes()));
            Ok(pass * p.passes() * (p.memory_kib() / MIN_MEMORY_KIB))
        });
        (probes, out)
    }

    #[test]
    fn memory_goes_up_before_passes() {
        // The machine of docs/evidence/kdf-calibration-v0.4.md: 128 MiB and
        // 16 passes in 706 ms. The same wait pays for twice the memory.
        let (probes, out) = run(DESKTOP, Duration::from_micros(22_069));
        assert_eq!(probes, [(64, 1), (256, 8)]);
        let (params, elapsed) = out.unwrap();
        assert_eq!(params, KdfParams::new(DESKTOP, 8).unwrap());
        assert_eq!(elapsed, Duration::from_micros(706_208));
        // The Windows runner of the same document.
        let (probes, out) = run(DESKTOP, Duration::from_micros(31_439));
        assert_eq!(probes, [(64, 1), (256, 5)]);
        assert_eq!(out.unwrap().0, KdfParams::new(DESKTOP, 5).unwrap());
        // A phone stops at half as much.
        let (_, out) = run(PHONE, Duration::from_millis(40));
        assert_eq!(out.unwrap().0, KdfParams::new(PHONE, 9).unwrap());
    }

    #[test]
    fn a_slower_machine_takes_the_most_memory_that_fits_in_a_second() {
        for (pass, memory, passes) in [
            (250, 256, 1),
            (251, 128, 1),
            (500, 128, 1),
            (501, 64, 1),
            (1200, 64, 1),
        ] {
            let (probes, out) = run(DESKTOP, Duration::from_millis(pass));
            let (params, _) = out.unwrap();
            assert_eq!(
                (params.memory_kib() / 1024, params.passes()),
                (memory, passes),
                "{pass} ms a pass"
            );
            assert!(probes.len() <= 3);
        }
    }

    #[test]
    fn overshoot_is_reduced_and_measured_again_instead_of_returned() {
        let mut probes = Vec::new();
        let (params, elapsed) = calibrate_with(DESKTOP, |p| {
            probes.push((p.memory_kib() / 1024, p.passes()));
            // A quick initial sample predicts too many passes.
            Ok(Duration::from_millis(if p.memory_kib() == MIN_MEMORY_KIB {
                10
            } else {
                150 * u64::from(p.passes())
            }))
        })
        .unwrap();
        assert_eq!(probes, [(64, 1), (256, 8), (256, 8), (256, 5)]);
        assert_eq!(params.passes(), 5);
        assert_eq!(elapsed, Duration::from_millis(750));
    }

    #[test]
    fn one_slow_moment_does_not_rule_out_what_the_machine_can_do() {
        // 2026-12-23, a Mac in use: one of five calibrations settled on 256
        // MiB and a single pass, 373 ms, where four passes take 644.
        let pass = |p: KdfParams| {
            Duration::from_millis(22) * p.passes() * (p.memory_kib() / MIN_MEMORY_KIB)
        };
        let honest = calibrate_with(DESKTOP, |p| Ok(pass(p))).unwrap().0;
        for busy in 0..3 {
            let mut probes = 0;
            let (params, elapsed) = calibrate_with(DESKTOP, |p| {
                probes += 1;
                Ok(pass(p) * if probes == busy + 1 { 12 } else { 1 })
            })
            .unwrap();
            assert_eq!(params, honest, "busy at probe {busy}");
            assert!((MIN..=MAX).contains(&elapsed));
        }
    }

    #[test]
    fn a_pass_that_turns_out_too_long_goes_back_to_less_memory() {
        let mut probes = Vec::new();
        let (params, elapsed) = calibrate_with(DESKTOP, |p| {
            probes.push((p.memory_kib() / 1024, p.passes()));
            Ok(Duration::from_millis(match p.memory_kib() / 1024 {
                64 => 100,
                128 => 200 * u64::from(p.passes()),
                // Out of physical memory: far from twice the time.
                _ => 5000,
            }))
        })
        .unwrap();
        assert_eq!(probes, [(64, 1), (256, 1), (256, 1), (128, 3)]);
        assert_eq!(params, KdfParams::new(PHONE, 3).unwrap());
        assert_eq!(elapsed, Duration::from_millis(600));
    }

    #[test]
    fn memory_that_cannot_be_reserved_falls_back_to_what_could() {
        for limit in [128, 64] {
            let (params, elapsed) = calibrate_with(DESKTOP, |p| {
                if p.memory_kib() / 1024 > limit {
                    return Err(Error::Memory);
                }
                Ok(Duration::from_millis(50) * p.passes() * (p.memory_kib() / MIN_MEMORY_KIB))
            })
            .unwrap();
            assert_eq!(params.memory_kib() / 1024, limit);
            assert!((MIN..=MAX).contains(&elapsed));
        }
        // Only the floor, once: still a vault.
        let mut calls = 0;
        let (params, _) = calibrate_with(DESKTOP, |_| {
            calls += 1;
            if calls == 1 {
                Ok(Duration::from_millis(100))
            } else {
                Err(Error::Memory)
            }
        })
        .unwrap();
        assert_eq!(params, KdfParams::new(MIN_MEMORY_KIB, 1).unwrap());
        assert_eq!(
            calibrate_with(DESKTOP, |_| Err(Error::Memory)),
            Err(Error::Memory)
        );
        // Any other error is not about size.
        let mut first = true;
        assert_eq!(
            calibrate_with(DESKTOP, |_| {
                if std::mem::take(&mut first) {
                    Ok(Duration::from_millis(100))
                } else {
                    Err(Error::KdfParameters)
                }
            }),
            Err(Error::KdfParameters)
        );
    }

    #[test]
    fn fast_or_zero_resolution_clock_stays_within_memory_work_and_probe_limits() {
        for top in [DESKTOP, PHONE] {
            for nanos in [0, 1, 1000, 2_000_000, 14_000_000, 40_000_000, 400_000_000] {
                let (probes, out) = run(top, Duration::from_nanos(nanos));
                let (params, elapsed) = out.unwrap();
                assert!(!probes.is_empty() && probes.len() <= MAX_PROBES);
                for (i, (memory, passes)) in probes.iter().enumerate() {
                    assert!((MIN_MEMORY_KIB..=top).contains(&(memory * 1024)));
                    assert!(memory * 1024 * passes <= MAX_WORK_KIB);
                    // Twice at most, and only one that was too slow.
                    let before = probes[..i].iter().filter(|p| *p == &(*memory, *passes));
                    let scale = if i <= 1 {
                        top / MIN_MEMORY_KIB
                    } else {
                        memory / 64 * passes
                    };
                    let slow = Duration::from_nanos(nanos) * scale > MAX;
                    assert!(before.count() <= usize::from(slow));
                }
                assert!(probes.contains(&(params.memory_kib() / 1024, params.passes())));
                assert_eq!(
                    elapsed,
                    Duration::from_nanos(nanos)
                        * params.passes()
                        * (params.memory_kib() / MIN_MEMORY_KIB)
                );
                if nanos == 0 {
                    assert_eq!(params, KdfParams::new(top, most_passes(top)).unwrap());
                }
            }
        }
    }

    #[test]
    fn timing_noise_is_bounded_and_returns_a_real_measurement() {
        let mut probes = Vec::new();
        let (params, elapsed) = calibrate_with(DESKTOP, |p| {
            let ms = if probes.len() % 2 == 0 { 100 } else { 1400 };
            probes.push((p, Duration::from_millis(ms)));
            Ok(Duration::from_millis(ms))
        })
        .unwrap();
        assert!(probes.len() <= MAX_PROBES);
        assert!(probes.contains(&(params, elapsed)));
        assert!(elapsed <= MAX);
    }

    #[test]
    fn what_was_calibrated_is_not_outgrown_and_what_an_older_version_chose_is() {
        for top in [DESKTOP, PHONE] {
            for millis in [0, 1, 14, 22, 40, 100, 200, 250, 251, 499, 501, 1200] {
                let (params, elapsed) = run(top, Duration::from_millis(millis)).1.unwrap();
                assert!(
                    !params.outgrown_under(top, elapsed),
                    "{millis} ms a pass, top {top}: {params:?} in {elapsed:?}"
                );
            }
        }
        // 128 MiB × 16 in 706 ms, from before memory came first.
        let old = KdfParams::new(PHONE, 16).unwrap();
        assert!(old.outgrown_under(DESKTOP, Duration::from_millis(706)));
        assert!(!old.outgrown_under(PHONE, Duration::from_millis(706)));
        // Measured while the machine was busy.
        let busy = KdfParams::new(DESKTOP, 2).unwrap();
        assert!(busy.outgrown_under(DESKTOP, Duration::from_millis(200)));
        assert!(!busy.outgrown_under(DESKTOP, Duration::from_millis(500)));
        // A slow machine stays where it is.
        let slow = KdfParams::new(MIN_MEMORY_KIB, 1).unwrap();
        assert!(!slow.outgrown_under(DESKTOP, Duration::from_millis(600)));
    }

    #[test]
    fn stronger_is_more_memory_or_the_same_with_more_passes() {
        let p = |memory: u32, passes| KdfParams::new(memory * 1024, passes).unwrap();
        assert!(p(256, 1).stronger_than(p(128, 16)));
        assert!(p(128, 3).stronger_than(p(128, 2)));
        assert!(!p(128, 2).stronger_than(p(128, 2)));
        assert!(!p(64, 16).stronger_than(p(128, 1)));
    }
}
