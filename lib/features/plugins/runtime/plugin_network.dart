import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

/// Names that only resolve inside the user's own network.
bool isLocalHostName(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      RegExp(r'\.(localhost|local|lan|home\.arpa|internal)$').hasMatch(h);
}

/// Loopback addresses: `127.0.0.0/8` and `::1`. The same device, not a
/// network, so the "local network" switch does not apply to them.
bool isLoopbackAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) return b[0] == 127;
  if (b.length != 16) return false;
  final mapped =
      b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
  if (mapped) return b[12] == 127;
  return b.sublist(0, 15).every((x) => x == 0) && b[15] == 1; // ::1
}

/// `localhost`, any `*.localhost` (RFC 6761), and a loopback IP literal.
bool isLoopbackHostName(String host) {
  final h = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  if (h == 'localhost' || h.endsWith('.localhost')) return true;
  final literal = InternetAddress.tryParse(h);
  return literal != null && isLoopbackAddress(literal);
}

/// Loopback, private, shared (CGNAT), link-local, unspecified and multicast
/// addresses: everything that is not a public internet host. Mirrors the
/// plugin frame policy, where loopback is handled apart from the rest.
bool isLocalNetworkAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return _isLocalIPv4(b);
  }
  if (b.length != 16) return true;
  if (b.every((x) => x == 0)) return true; // ::
  if (b.sublist(0, 15).every((x) => x == 0) && b[15] == 1) return true; // ::1
  final inner = _embeddedIPv4(b);
  if (inner != null) return _isLocalIPv4(inner);
  return (b[0] & 0xfe) == 0xfc || // fc00::/7
      (b[0] == 0xfe && (b[1] & 0x80) == 0x80) || // fe80::/10, fec0::/10
      b[0] == 0xff; // multicast
}

/// The IPv4 address an IPv6 one carries: mapped, compatible, NAT64 or 6to4.
List<int>? _embeddedIPv4(List<int> b) {
  if (b[0] == 0x20 && b[1] == 0x02) return b.sublist(2, 6);
  final zeros = b.sublist(0, 10).every((x) => x == 0);
  final mapped = zeros && b[10] == 0xff && b[11] == 0xff;
  final compatible = zeros && b[10] == 0 && b[11] == 0;
  final nat64 =
      b[0] == 0 &&
      b[1] == 0x64 &&
      b[2] == 0xff &&
      b[3] == 0x9b &&
      b.sublist(4, 12).every((x) => x == 0);
  return mapped || compatible || nat64 ? b.sublist(12) : null;
}

bool _isLocalIPv4(List<int> b) {
  final a = b[0], c = b[1];
  return a == 0 ||
      a == 10 ||
      a == 127 ||
      (a == 100 && c >= 64 && c < 128) ||
      (a == 169 && c == 254) ||
      (a == 172 && c >= 16 && c < 32) ||
      (a == 192 && c == 168) ||
      a >= 224;
}

/// Looks a name up; a test puts its own names here.
@visibleForTesting
Future<List<InternetAddress>> Function(String host) pluginHostLookup =
    InternetAddress.lookup;

/// The addresses [host] stands for, or null when one of them is on the user's
/// own network and the plugin has no [localNetwork] access. Throws a
/// [SocketException] when the name cannot be looked up: a host nobody could
/// check is not connected to.
///
/// This device is not the user's network; only general internet access and the
/// plugin's host list apply to it.
Future<List<InternetAddress>?> resolvePluginHost(
  String host, {
  required bool localNetwork,
}) async {
  final bare = host.replaceAll(RegExp(r'^\[|\]$'), '');
  final literal = InternetAddress.tryParse(bare);
  final List<InternetAddress> addresses;
  if (isLoopbackHostName(bare)) {
    // Whatever a name server says, these names mean this device.
    return literal != null
        ? [literal]
        : [InternetAddress.loopbackIPv4, InternetAddress.loopbackIPv6];
  } else if (literal != null) {
    addresses = [literal];
  } else {
    if (!localNetwork && isLocalHostName(bare)) return null;
    addresses = await pluginHostLookup(bare).timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw SocketException('Could not find $bare'),
    );
    if (addresses.isEmpty) throw SocketException('Could not find $bare');
  }
  return localNetwork || !addresses.any(isLocalNetworkAddress)
      ? addresses
      : null;
}

/// The connections of one plugin request, its redirects included.
///
/// A name is looked up once, when it is checked, and the request goes to the
/// addresses that were checked: looking it up again on connecting could give
/// another answer. Certificates are still checked against the name.
class PluginConnections {
  PluginConnections({required this.localNetwork});

  final bool localNetwork;
  final _checked = <String, List<InternetAddress>>{};

  /// Whether the plugin may connect to [host]; from then on requests to it go
  /// to the addresses found here.
  Future<bool> allow(String host) async {
    final addresses = await resolvePluginHost(host, localNetwork: localNetwork);
    if (addresses == null) return false;
    _checked[host.toLowerCase()] = addresses;
    return true;
  }

  Dio client(BaseOptions options) =>
      Dio(options)
        ..httpClientAdapter = IOHttpClientAdapter(createHttpClient: _client);

  HttpClient _client() => HttpClient()
    // A proxy looks names up by itself, so nothing here could say where the
    // request ends up.
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, _, _) async {
      final addresses = _checked[uri.host.toLowerCase()];
      if (addresses == null) throw SocketException('${uri.host} not checked');
      final attempts = _Attempts(addresses, uri.port);
      return ConnectionTask.fromSocket(
        uri.scheme == 'https'
            ? attempts.socket.then(
                (socket) => SecureSocket.secure(socket, host: uri.host),
              )
            : attempts.socket,
        attempts.cancel,
      );
    };
}

/// Connects to the first of several addresses that answers. The next one is
/// tried when the one before fails or takes longer than a moment, so a host
/// with a dead address stays reachable.
class _Attempts {
  _Attempts(this._addresses, this._port) {
    _next();
  }

  static const _head = Duration(milliseconds: 250);

  final List<InternetAddress> _addresses;
  final int _port;
  final _done = Completer<Socket>();
  final _running = <ConnectionTask<Socket>>[];
  Timer? _timer;
  Socket? _connected;
  int _started = 0;
  int _failed = 0;

  Future<Socket> get socket => _done.future;

  void cancel() {
    _stop();
    _connected?.destroy();
    if (!_done.isCompleted) {
      _done.completeError(const SocketException('Connection cancelled'));
    }
  }

  void _stop() {
    _timer?.cancel();
    for (final task in _running) {
      task.cancel();
    }
  }

  void _next() {
    _timer?.cancel();
    if (_done.isCompleted || _started >= _addresses.length) return;
    final address = _addresses[_started++];
    if (_started < _addresses.length) _timer = Timer(_head, _next);
    unawaited(_try(address));
  }

  Future<void> _try(InternetAddress address) async {
    try {
      final task = await Socket.startConnect(address, _port);
      if (_done.isCompleted) return task.cancel();
      _running.add(task);
      final socket = await task.socket;
      if (_done.isCompleted) return socket.destroy();
      _running.remove(task);
      _connected = socket;
      _done.complete(socket);
      _stop();
    } catch (error, stack) {
      _failed++;
      if (_done.isCompleted) return;
      if (_failed == _addresses.length) {
        _done.completeError(error, stack);
      } else {
        _next();
      }
    }
  }
}
