//! A plaintext vault as OpenWard 0.3.4 writes it. `make.sh` runs it from
//! the tag.
include!("items-0.3.4.rs");

fn main() {
    let path = std::env::args().nth(1).expect("usage: fixture <vault.sqlite>");
    fill(&mut Vault::open(std::path::Path::new(&path)).unwrap());
}
