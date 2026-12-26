//! Several requests on their way from one task.

use std::future::Future;
use std::pin::Pin;
use std::task::Poll;

use crate::Result;

/// Futures polled together on the task that holds them, each in turn: when
/// it stops (a job paused or cancelled), they stop with it.
pub(crate) struct InFlight<'a, T> {
    futures: Vec<Pin<Box<dyn Future<Output = T> + Send + 'a>>>,
}

impl<T> Default for InFlight<'_, T> {
    fn default() -> Self {
        Self {
            futures: Vec::new(),
        }
    }
}

impl<'a, T> InFlight<'a, T> {
    pub(crate) fn len(&self) -> usize {
        self.futures.len()
    }

    pub(crate) fn push(&mut self, future: impl Future<Output = T> + Send + 'a) {
        self.futures.push(Box::pin(future));
    }

    /// What the next one to finish gives; `None` when there are none.
    pub(crate) async fn next(&mut self) -> Option<T> {
        if self.futures.is_empty() {
            return None;
        }
        std::future::poll_fn(|cx| {
            for k in 0..self.futures.len() {
                if let Poll::Ready(out) = self.futures[k].as_mut().poll(cx) {
                    drop(self.futures.swap_remove(k));
                    return Poll::Ready(Some(out));
                }
            }
            Poll::Pending
        })
        .await
    }
}

/// What `ask` gives for each number below `count`, in their order, with up to
/// `limit` of them on their way at once. The first error ends it, and lets go
/// of the rest: nothing asked this way may leave something open on the server.
pub(crate) async fn in_order<'a, T, F>(
    count: usize,
    limit: usize,
    ask: impl Fn(usize) -> F,
) -> Result<Vec<T>>
where
    T: Send + 'a,
    F: Future<Output = Result<T>> + Send + 'a,
{
    let mut flight = InFlight::default();
    let mut out: Vec<Option<T>> = (0..count).map(|_| None).collect();
    let mut waiting = 0..count;
    loop {
        while flight.len() < limit
            && let Some(k) = waiting.next()
        {
            let asked = ask(k);
            flight.push(async move { (k, asked.await) });
        }
        let Some((k, got)) = flight.next().await else {
            return Ok(out.into_iter().flatten().collect());
        };
        out[k] = Some(got?);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Error;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::time::Duration;

    #[tokio::test]
    async fn answers_keep_their_order_and_the_first_error_ends_it() {
        let (now, most) = (AtomicUsize::new(0), AtomicUsize::new(0));
        let ask = |k: usize| {
            let (now, most) = (&now, &most);
            async move {
                most.fetch_max(now.fetch_add(1, Ordering::Relaxed) + 1, Ordering::Relaxed);
                // Every other one is answered before the one asked before it.
                tokio::time::sleep(Duration::from_millis(if k.is_multiple_of(2) {
                    20
                } else {
                    1
                }))
                .await;
                now.fetch_sub(1, Ordering::Relaxed);
                if k == 70 { Err(Error::Lost) } else { Ok(k) }
            }
        };
        let all = in_order(50, 8, ask).await.unwrap();
        assert_eq!(all, (0..50).collect::<Vec<_>>());
        assert_eq!(most.load(Ordering::Relaxed), 8);
        assert_eq!(in_order(0, 8, ask).await, Ok(Vec::new()));
        assert_eq!(in_order(99, 8, ask).await, Err(Error::Lost));
    }
}
