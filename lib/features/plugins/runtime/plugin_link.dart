import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// A web link a plugin wants opened, in the one form that is shown to the user
/// and opened: what the address says about its host is what the browser gets.
class PluginLink {
  const PluginLink._(this.uri, this.host);

  /// Without a user name or password, which only make an address read like
  /// another one, and with an ASCII host.
  final Uri uri;

  /// What an answer is remembered for: the whole host, without its port.
  final String host;

  /// The host as shown, with a port that is not the usual one.
  String get destination => uri.hasPort ? '$host:${uri.port}' : host;

  /// Null for anything that is not an ordinary web link.
  static PluginLink? parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme)) {
      return null;
    }
    final host = _asciiHost(uri.host);
    if (host == null) return null;
    final port = uri.hasPort ? uri.port : null;
    if (port != null && (port < 1 || port > 65535)) return null;
    return PluginLink._(
      Uri(
        scheme: uri.scheme,
        host: host,
        port: port,
        path: uri.path,
        query: uri.hasQuery ? uri.query : null,
        fragment: uri.hasFragment ? uri.fragment : null,
      ),
      host,
    );
  }
}

final _hostName = RegExp(
  r'^(?=.{1,253}$)[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?'
  r'(\.[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?)*$',
);
final _ipv6 = RegExp(r'^[0-9a-f:.]+$');

/// [host] as a name server is asked for it, or null when it is not a host.
String? _asciiHost(String host) {
  String name;
  try {
    name = Uri.decodeComponent(host);
  } catch (_) {
    return null;
  }
  // The full stops of other scripts divide a name like the plain one does.
  name = unorm
      .nfkc(name)
      .toLowerCase()
      .replaceAll(RegExp('[\u3002\uff0e\uff61]'), '.');
  if (name.contains(':')) return _ipv6.hasMatch(name) ? name : null;
  if (name.endsWith('.')) name = name.substring(0, name.length - 1);
  final ascii = [
    for (final label in name.split('.'))
      label.codeUnits.every((c) => c < 0x80)
          ? label
          : 'xn--${_punycode(label)}',
  ].join('.');
  return _hostName.hasMatch(ascii) ? ascii : null;
}

/// RFC 3492.
String _punycode(String label) {
  final input = label.runes.toList();
  final out = StringBuffer()
    ..writeAll(input.where((c) => c < 0x80).map(String.fromCharCode));
  final basic = out.length;
  if (basic > 0) out.write('-');
  String digit(int d) => String.fromCharCode(d < 26 ? 0x61 + d : 0x30 + d - 26);
  var n = 0x80;
  var delta = 0;
  var bias = 72;
  var handled = basic;
  while (handled < input.length) {
    final next = input.where((c) => c >= n).reduce((a, b) => a < b ? a : b);
    delta += (next - n) * (handled + 1);
    n = next;
    for (final c in input) {
      if (c < n) delta++;
      if (c != n) continue;
      var q = delta;
      for (var k = 36; ; k += 36) {
        final t = (k - bias).clamp(1, 26);
        if (q < t) break;
        out.write(digit(t + (q - t) % (36 - t)));
        q = (q - t) ~/ (36 - t);
      }
      out.write(digit(q));
      delta = handled == basic ? delta ~/ 700 : delta ~/ 2;
      delta += delta ~/ (handled + 1);
      var k = 0;
      while (delta > 455) {
        delta ~/= 35;
        k += 36;
      }
      bias = k + 36 * delta ~/ (delta + 38);
      delta = 0;
      handled++;
    }
    delta++;
    n++;
  }
  return out.toString();
}
