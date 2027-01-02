// Files of ~/.ssh that this app made, changed or deleted. The vault tells of
// what it keeps; of those nobody does, so whoever touches one says so here.

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Goes up with each change. The keys listen, and so do the identities,
/// which say which of theirs are missing here.
class SshFiles extends Notifier<int> {
  @override
  int build() => 0;

  /// A file changed, or may have: also after a failure. Take the notifier
  /// before the first `await`, as that of the vault's changes.
  void changed() => state++;
}

final sshFilesProvider = NotifierProvider<SshFiles, int>(SshFiles.new);
