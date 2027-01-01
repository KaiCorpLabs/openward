// The systems a host can run, by the code the core gives them.

/// The systems there are, in the picker's order (families together);
/// «?» is unknown.
const systemCodes = [
  'deb',
  'ubu',
  'mint',
  'pop',
  'elem',
  'zor',
  'kali',
  'rpi',
  'fed',
  'rhel',
  'cent',
  'rock',
  'alma',
  'arch',
  'manj',
  'endv',
  'alp',
  'suse',
  'nix',
  'gent',
  'void',
  'owrt',
  'bsd',
  'obsd',
  'nbsd',
  'mac',
  'win',
  'lnx',
  '?',
];

/// What a system's code stands for, a name that is the same in every
/// language; null when it is not one of [systemCodes] or is unknown.
String? systemBrand(String code) => switch (code) {
  'deb' => 'Debian',
  'ubu' => 'Ubuntu',
  'mint' => 'Linux Mint',
  'pop' => 'Pop!_OS',
  'elem' => 'elementary OS',
  'zor' => 'Zorin OS',
  'kali' => 'Kali Linux',
  'rpi' => 'Raspberry Pi OS',
  'fed' => 'Fedora',
  'rhel' => 'Red Hat',
  'cent' => 'CentOS',
  'rock' => 'Rocky Linux',
  'alma' => 'AlmaLinux',
  'arch' => 'Arch',
  'manj' => 'Manjaro',
  'endv' => 'EndeavourOS',
  'alp' => 'Alpine',
  'suse' => 'openSUSE',
  'nix' => 'NixOS',
  'gent' => 'Gentoo',
  'void' => 'Void Linux',
  'owrt' => 'OpenWrt',
  'bsd' => 'FreeBSD',
  'obsd' => 'OpenBSD',
  'nbsd' => 'NetBSD',
  'mac' => 'macOS',
  'win' => 'Windows',
  'lnx' => 'Linux',
  _ => null,
};

/// Whether a host's system is told: «?» is as unknown as none.
bool systemKnown(String? code) => code != null && code != '?';
