import 'dart:async';

/// Only an explicit Tomatolog test clock overrides production wall time.
DateTime appNow() => Zone.current[#tomatologNow] as DateTime? ?? DateTime.now();
