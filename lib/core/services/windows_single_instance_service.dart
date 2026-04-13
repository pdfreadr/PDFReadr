import 'dart:async';
import 'dart:convert';
import 'dart:io';

class WindowsSingleInstanceBootstrapResult {
  const WindowsSingleInstanceBootstrapResult._({
    required this.isPrimaryInstance,
    required this.launchArguments,
    this.service,
  });

  final bool isPrimaryInstance;
  final List<String> launchArguments;
  final WindowsSingleInstanceService? service;

  factory WindowsSingleInstanceBootstrapResult.primary({
    required List<String> launchArguments,
    WindowsSingleInstanceService? service,
  }) {
    return WindowsSingleInstanceBootstrapResult._(
      isPrimaryInstance: true,
      launchArguments: List<String>.unmodifiable(launchArguments),
      service: service,
    );
  }

  factory WindowsSingleInstanceBootstrapResult.secondary() {
    return const WindowsSingleInstanceBootstrapResult._(
      isPrimaryInstance: false,
      launchArguments: <String>[],
    );
  }
}

class WindowsActivationRequest {
  const WindowsActivationRequest({required this.arguments});

  final List<String> arguments;
}

class WindowsSingleInstanceService {
  WindowsSingleInstanceService._(this._serverSocket);

  static const int _port = 43657;
  static const String _loopbackAddress = '127.0.0.1';
  static const Duration _connectTimeout = Duration(milliseconds: 900);
  static const Duration _socketFlushTimeout = Duration(milliseconds: 500);
  static const Duration _clientReadTimeout = Duration(seconds: 2);

  final ServerSocket _serverSocket;
  final StreamController<WindowsActivationRequest> _requests =
      StreamController<WindowsActivationRequest>.broadcast();
  final List<WindowsActivationRequest> _pendingRequests =
      <WindowsActivationRequest>[];

  Stream<WindowsActivationRequest> get requests => _requests.stream;

  List<WindowsActivationRequest> takePendingRequests() {
    final pending = List<WindowsActivationRequest>.unmodifiable(
      _pendingRequests,
    );
    _pendingRequests.clear();
    return pending;
  }

  static Future<WindowsSingleInstanceBootstrapResult> initialize({
    required List<String> launchArguments,
  }) async {
    if (!Platform.isWindows) {
      return WindowsSingleInstanceBootstrapResult.primary(
        launchArguments: launchArguments,
      );
    }

    try {
      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        _port,
        shared: false,
      );
      final service = WindowsSingleInstanceService._(server);
      service._listen();
      return WindowsSingleInstanceBootstrapResult.primary(
        launchArguments: launchArguments,
        service: service,
      );
    } on SocketException {
      final forwarded = await _forwardToPrimary(launchArguments);
      if (forwarded) {
        return WindowsSingleInstanceBootstrapResult.secondary();
      }

      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        _port,
        shared: false,
      );
      final service = WindowsSingleInstanceService._(server);
      service._listen();
      return WindowsSingleInstanceBootstrapResult.primary(
        launchArguments: launchArguments,
        service: service,
      );
    }
  }

  static Future<bool> _forwardToPrimary(List<String> launchArguments) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        _loopbackAddress,
        _port,
        timeout: _connectTimeout,
      );
      final payload = jsonEncode(<String, Object?>{
        'type': 'activate',
        'args': launchArguments,
      });
      socket.writeln(payload);
      await socket.flush().timeout(_socketFlushTimeout);
      return true;
    } catch (_) {
      return false;
    } finally {
      await socket?.close();
      socket?.destroy();
    }
  }

  void _listen() {
    _serverSocket.listen((client) {
      unawaited(_handleClient(client));
    });
  }

  Future<void> dispose() async {
    await _serverSocket.close();
    await _requests.close();
  }

  Future<void> _handleClient(Socket client) async {
    try {
      final lines = await client
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList()
          .timeout(_clientReadTimeout);
      for (final line in lines) {
        final request = _parseRequest(line);
        if (request != null) {
          _pendingRequests.add(request);
          _requests.add(request);
        }
      }
    } catch (_) {
      // Ignore malformed or partial activation payloads from failed launches.
    } finally {
      await client.close();
      client.destroy();
    }
  }

  WindowsActivationRequest? _parseRequest(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map<Object?, Object?>) {
        return null;
      }
      if (decoded['type'] != 'activate') {
        return null;
      }
      final rawArgs = decoded['args'];
      if (rawArgs is! List) {
        return const WindowsActivationRequest(arguments: <String>[]);
      }
      return WindowsActivationRequest(
        arguments: rawArgs
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList(growable: false),
      );
    } catch (_) {
      return null;
    }
  }
}
