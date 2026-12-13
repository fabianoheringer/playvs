// Número de versão MAJOR.MINOR.PATCH (spec 0005), comparado número a número.

class SemVer implements Comparable<SemVer> {
  const SemVer(this.major, this.minor, this.patch);

  static final RegExp _re = RegExp(r'^v?(\d{1,6})\.(\d{1,6})\.(\d{1,6})$');

  /// Lê "1.2.3" ou "v1.2.3"; nulo se não for uma versão.
  static SemVer? tryParse(String? text) {
    final m = _re.firstMatch((text ?? '').trim());
    if (m == null) return null;
    return SemVer(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  static SemVer parse(String text) =>
      tryParse(text) ?? (throw FormatException('versão inválida: "$text" (esperado MAJOR.MINOR.PATCH)'));

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(SemVer o) {
    if (major != o.major) return major.compareTo(o.major);
    if (minor != o.minor) return minor.compareTo(o.minor);
    return patch.compareTo(o.patch);
  }

  bool operator >(SemVer o) => compareTo(o) > 0;
  bool operator <(SemVer o) => compareTo(o) < 0;
  bool operator >=(SemVer o) => compareTo(o) >= 0;
  bool operator <=(SemVer o) => compareTo(o) <= 0;

  @override
  bool operator ==(Object other) => other is SemVer && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}
