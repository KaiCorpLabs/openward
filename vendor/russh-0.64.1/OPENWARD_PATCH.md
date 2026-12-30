# OpenWard patch to russh 0.64.1

This directory contains the crates.io russh 0.64.1 package. Its archive SHA-256
is `ba61e87b9ec9a39a59a6bbed4c0b8ff7fb07073405b24a767a1f2c8560ac8f58`;
`.cargo_vcs_info.json` retains the upstream Git revision. The upstream Apache
license is included. Registry cache markers/checksums and the package's own
lockfile are omitted: OpenWard uses `core/Cargo.lock`.

OpenWard changes these upstream source files:

- `src/client/kex.rs`: the actual KEX signature must use the negotiated
  host-key algorithm before its cryptographic verification succeeds. The
  same path handles the initial exchange, rekeys and host certificates.
- `src/client/mod.rs`: exports that verification function so OpenWard's
  regression suite can exercise it with real RSA signatures, without a
  second implementation of the check. D6 also wraps queued keyboard-interactive
  responses in an owned `AuthResponse(Zeroizing<String>)` on entry; they are redacted from Debug.
- `src/client/encrypted.rs`: encodes those zeroizing responses by borrowed str,
  preserving the wire protocol and releasing/wiping queue-owned values after use.
- For connections that several panes share (CX-108), where one channel is not to
  stop or take the place of the others:
  - `src/client/encrypted.rs`, `src/client/mod.rs` (`Unclaimed`): a channel whose
    confirmation comes when whoever opened it no longer waits is closed. It would
    stay open, and count against the server's `MaxSessions`, until the last pane
    went. `src/client/session.rs` (`close`) forgets a channel closed from here,
    whose entry stayed for as long as the connection did.
  - `src/client/encrypted.rs`, `src/channels/mod.rs` (`grow`): a window adjustment
    is added to what the writers have left instead of put in its place. They take
    their part as they queue the data, so the value the session knows is larger:
    they went over the window, and with data pending on one channel russh sends
    nothing on any. The first window is set where the adjustments are, in the
    order they come. What is pending is also dropped when the server closes the
    channel.
  - `src/client/mod.rs` (`take_in`, `caught_up`), `src/session.rs` (`use_window`),
    `src/channels/channel_ref.rs` (`is_behind`): the window of a channel whose
    reader falls behind is not opened again until it catches up. Upstream opens it
    as the data comes, so the only brake was the session's loop waiting for that
    reader, with everything else on the connection. OpenWard gives channels room
    for a whole window (`channel_buffer_size`).
  - `src/channels/channel_ref.rs` (`send_data`, `flush`): what comes in small
    packets for a reader that is behind is queued together. The window counts
    bytes and the queue messages, so a program that writes a byte at a time
    filled the second long before the first.

- `src/client/mod.rs` (`connect_stream`): the session's task ends if whoever waits for
  the first key exchange goes (CX-131). Upstream leaves it running, and until that
  exchange is done it does not look at its handle: with a server that says who it is
  and nothing else, each attempt left a task and a socket open.
- `src/client/encrypted.rs` (`USERAUTH_BANNER`): a banner that is not UTF-8 is read as
  far as it can be (CX-130). Upstream ends the connection.
- `src/client/mod.rs`, `src/client/encrypted.rs` (`global_request_answered`): the
  handler hears of each answer to a global request (CX-117). They say nothing of what
  they are to, and russh gives them out in order: a server that skips one, a
  `tcpip-forward` say, leaves the last ping without its own, and looked gone.
- `src/client/mod.rs` (`Handle::closed`): waits for what `is_closed` tells (CX-132), so
  that whoever goes over a connection does not have to ask every second. The handler
  is no substitute: it hears of the end after the stream is shut down, which may wait
  for a peer that is gone.
- `src/client/mod.rs` (`server_sig_algs`): what the server says it takes of the user's
  keys (CX-126). `best_supported_rsa_hash` gives the same answer for one that does not
  say, where SHA-2 is worth a try, and for one that takes no RSA key.
- `src/keys/agent/client.rs` (`request_identities`): an identity of the agent that
  cannot be read is left out (CX-105). Upstream gives an error for the whole list,
  so one key of a kind `ssh-key` does not know hid all the others. A comment that is
  not UTF-8 does not make it unreadable either.
- `src/keys/agent/server.rs` (`try_sign`): signs with the hash that it is asked for.
  Upstream does not read it, and signs with SHA-1 with every RSA key, which its own
  client refuses. Only tests run this agent.
- `src/keys/format/mod.rs` (`decode_secret_key`): its copies of the text and the bytes
  of an OpenSSH, PEM or PKCS#8 key, which upstream leaves in memory, are wiped once it
  is read. PuTTY's go to `ssh-key`, which does not wipe its own.

D6 does not introduce the password Method drop/Debug protections: those already
exist upstream. Keeping strings zeroizing at this boundary does not promise to
wipe all packet buffers or library allocations.

No algorithms, trust checks or cryptographic verification are removed. The
guard enforces the negotiated algorithm, so explicitly negotiated legacy
`ssh-rsa` remains possible while a peer cannot send it after negotiating
RSA/SHA-2. The certificate authority's signature is distinct from the KEX
signature and retains its existing validation.

When replacing this patch with an upstream release, keep the mismatch tests
in `openward-ssh` and confirm the upstream check covers rekey as well as the
initial exchange. Do not drop the guard merely because key negotiation
filters SHA-1: the decoded signature carries its own algorithm.
