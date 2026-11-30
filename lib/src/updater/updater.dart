import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'github.dart';

enum UpdatePhase { idle, checking, upToDate, available, downloading, ready, error }

@immutable
class UpdateState {
  const UpdateState(this.phase, {this.update, this.progress = 0, this.message, this.file, this.needsPermission = false});

  final UpdatePhase phase;
  final UpdateInfo? update;
  final double progress;
  final String? message;
  final File? file;

  /// Android has not yet allowed this app to install updates; Settings was opened.
  final bool needsPermission;
}

/// Device facts from the native side of the plugin.
class DeviceInfo {
  const DeviceInfo({required this.version, required this.abis, required this.freeBytes, required this.packageName, this.installedBytes = 0});
  final String version;
  final List<String> abis;
  final int freeBytes;
  final String packageName;

  /// Size of the installed app (its APK), shown next to the version in Settings.
  final int installedBytes;
}

/// The update download Android's download manager is working on, kept across app restarts.
@immutable
class PendingDownload {
  const PendingDownload({required this.id, required this.update});
  final int id;
  final UpdateInfo update;

  Map<String, Object?> toJson() => {
        'id': id,
        'version': update.version,
        'notes': update.notes,
        'pageUrl': update.pageUrl,
        'apkUrl': update.apkUrl,
        'apkName': update.apkName,
        'sizeBytes': update.sizeBytes,
        'sha256': update.sha256,
      };

  static PendingDownload? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final version = raw['version'];
    final apkUrl = raw['apkUrl'];
    if (id is! int || version is! String || apkUrl is! String) return null;
    return PendingDownload(
      id: id,
      update: UpdateInfo(
        version: version,
        notes: raw['notes'] is String ? raw['notes'] as String : '',
        pageUrl: raw['pageUrl'] is String ? raw['pageUrl'] as String : '',
        apkUrl: apkUrl,
        apkName: raw['apkName'] is String ? raw['apkName'] as String : 'update.apk',
        sizeBytes: raw['sizeBytes'] is int ? raw['sizeBytes'] as int : 0,
        sha256: raw['sha256'] is String ? raw['sha256'] as String : null,
      ),
    );
  }
}

/// What the app should show for a download, from Android's download-manager status.
/// Pure so it can be tested: [status] is pending, running, paused, successful, failed or missing.
UpdatePhase phaseForDownload(String status) => switch (status) {
      'pending' || 'running' || 'paused' => UpdatePhase.downloading,
      'successful' => UpdatePhase.ready,
      'failed' => UpdatePhase.error,
      _ => UpdatePhase.available,
    };

/// Checks GitHub releases for a newer APK, downloads and verifies it, and hands it to Android's installer.
///
/// Checks once every time the app opens, and again when it returns to the foreground
/// after [resumeRecheck]. Settings can call [check] at any time.
class BasaltUpdater extends ChangeNotifier with WidgetsBindingObserver {
  BasaltUpdater._();

  static final BasaltUpdater instance = BasaltUpdater._();
  static const _channel = MethodChannel('dev.basalt/updater');
  static const resumeRecheck = Duration(minutes: 15);
  static const _kLast = 'basalt.updater.lastCheckAt';
  static const _kSkipped = 'basalt.updater.skipped';
  static const _kPending = 'basalt.updater.pending';

  String _owner = '';
  String _repo = '';
  bool _started = false;
  DeviceInfo? _device;
  Timer? _poll;
  bool _verifying = false;

  UpdateState _state = const UpdateState(UpdatePhase.idle);
  UpdateState get state => _state;

  String get currentVersion => _device?.version ?? '';

  /// Size of the installed app in bytes (0 when unknown).
  int get installedBytes => _device?.installedBytes ?? 0;

  void _set(UpdateState s) {
    _state = s;
    notifyListeners();
  }

  /// Call once from main() after `WidgetsFlutterBinding.ensureInitialized()`.
  Future<void> start({required String owner, required String repo}) async {
    _owner = owner;
    _repo = repo;
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    await _loadDevice();
    _clearOldCache();
    await _restore();
    unawaited(check(silent: true));
  }

  Future<DeviceInfo?> _loadDevice() async {
    if (_device != null) return _device;
    if (!Platform.isAndroid) return null;
    try {
      final info = await _channel.invokeMapMethod<String, Object?>('info');
      if (info == null) return null;
      _device = DeviceInfo(
        version: (info['version'] as String?) ?? '0.0.0',
        abis: [for (final a in (info['abis'] as List? ?? const [])) a.toString()],
        freeBytes: (info['freeBytes'] as num?)?.toInt() ?? 0,
        packageName: (info['packageName'] as String?) ?? '',
        installedBytes: (info['installedBytes'] as num?)?.toInt() ?? 0,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('basalt updater: device info failed: $e');
    }
    return _device;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      // The download keeps going in Android's download manager; only the progress polling stops.
      _stopPolling();
      return;
    }
    unawaited(() async {
      await _restore();
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_kLast) ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - last > resumeRecheck.inMilliseconds) {
        await check(silent: true);
      }
    }());
  }

  bool get _busy => _state.phase == UpdatePhase.checking || _state.phase == UpdatePhase.downloading;

  /// Ask GitHub for a newer release. Silent checks never show "up to date" or errors.
  Future<void> check({bool silent = false}) async {
    if (_busy || _state.phase == UpdatePhase.ready) return;
    if (_owner.isEmpty) return;
    final device = await _loadDevice();
    if (device == null) {
      if (!silent) _set(const UpdateState(UpdatePhase.error, message: 'Updates are only available on Android.'));
      return;
    }
    final before = _state;
    if (!silent) _set(const UpdateState(UpdatePhase.checking));
    final result = await _fetch(device);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLast, DateTime.now().millisecondsSinceEpoch);

    switch (result) {
      case UpdateAvailable(:final update):
        if (silent && prefs.getString(_kSkipped) == update.version) {
          _set(before.phase == UpdatePhase.checking ? const UpdateState(UpdatePhase.idle) : before);
        } else {
          _set(UpdateState(UpdatePhase.available, update: update));
        }
      case UpToDate():
        _set(silent ? (before.phase == UpdatePhase.available ? before : const UpdateState(UpdatePhase.idle)) : const UpdateState(UpdatePhase.upToDate));
      case UpdateUnavailable(:final reason):
        if (silent) {
          if (_state.phase == UpdatePhase.checking) _set(const UpdateState(UpdatePhase.idle));
        } else {
          _set(UpdateState(UpdatePhase.error, message: _reasonText(reason)));
        }
    }
  }

  String _reasonText(UnavailableReason r) => switch (r) {
        UnavailableReason.offline => "Couldn't check for updates. Check your connection and try again.",
        UnavailableReason.rateLimited => 'Too many update checks right now. Try again in a few minutes.',
        UnavailableReason.noRelease => 'No update has been published yet.',
        UnavailableReason.noApk => "The latest version isn't available for this phone yet.",
        UnavailableReason.serverError => "Couldn't check for updates right now. Try again later.",
      };

  Future<CheckResult> _fetch(DeviceInfo device) async {
    final uri = Uri.parse('https://api.github.com/repos/$_owner/$_repo/releases/latest');
    http.Response res;
    try {
      res = await http.get(uri, headers: {'Accept': 'application/vnd.github+json'}).timeout(const Duration(seconds: 10));
    } catch (_) {
      return const UpdateUnavailable(UnavailableReason.offline);
    }
    if (res.statusCode == 404) return const UpdateUnavailable(UnavailableReason.noRelease);
    if (res.statusCode == 403 || res.statusCode == 429) return const UpdateUnavailable(UnavailableReason.rateLimited);
    if (res.statusCode != 200) return const UpdateUnavailable(UnavailableReason.serverError);
    Release? release;
    try {
      release = Release.tryParse(jsonDecode(res.body));
    } catch (_) {
      release = null;
    }
    if (release == null) return const UpdateUnavailable(UnavailableReason.serverError);

    String? sidecar;
    final apk = pickApk(release.assets, device.abis);
    if (apk != null && apk.digest == null) {
      final sums = release.assets.where((a) => a.name == '${apk.name}.sha256').firstOrNull;
      if (sums != null) {
        try {
          final r = await http.get(Uri.parse(sums.url)).timeout(const Duration(seconds: 10));
          if (r.statusCode == 200) sidecar = r.body;
        } catch (_) {
          // No checksum; Android's signature check on install still applies.
        }
      }
    }
    // CI only (an adb intent extra): treat the latest release as new so a real download can be tested.
    var testMode = false;
    try {
      testMode = await _channel.invokeMethod<bool>('testMode') ?? false;
    } catch (_) {}
    return evaluateRelease(release, testMode ? '0.0.0' : device.version, sidecar: sidecar, abis: device.abis);
  }

  /// Hand the download to Android's download manager, so it keeps going when the person leaves
  /// the app or the phone sleeps. Progress is polled while the app is visible.
  Future<void> download() async {
    final update = _state.update;
    if (update == null || _busy) return;
    final device = await _loadDevice();
    if (device != null && device.freeBytes > 0 && device.freeBytes < update.sizeBytes * 2) {
      _set(UpdateState(UpdatePhase.error, update: update, message: 'Not enough free storage to download the update.'));
      return;
    }
    try {
      final id = await _channel.invokeMethod<int>('enqueue', {
        'url': update.apkUrl,
        'name': 'update-${update.version}.apk',
        'version': update.version,
      });
      if (id == null) throw const _Failure('Could not start the download.');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPending, jsonEncode(PendingDownload(id: id, update: update).toJson()));
      _set(UpdateState(UpdatePhase.downloading, update: update, progress: 0));
      _startPolling();
    } catch (_) {
      _set(UpdateState(UpdatePhase.error, update: update, message: 'Could not start the download. Try again.'));
    }
  }

  Future<PendingDownload?> _pending() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPending);
    if (raw == null) return null;
    try {
      return PendingDownload.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> _forget({int? removeId}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kPending);
    try {
      if (removeId != null) {
        await _channel.invokeMethod('remove', {'id': removeId});
      } else {
        await _channel.invokeMethod('forget');
      }
    } catch (_) {}
  }

  /// Picks up a download that ran while the app was closed or in the background.
  Future<void> _restore() async {
    if (!Platform.isAndroid) return;
    final pending = await _pending();
    if (pending == null) return;
    // The update has been installed (or is older than what is installed): clean up.
    // (Not in the CI test mode, which deliberately downloads the version already installed.)
    var testMode = false;
    try {
      testMode = await _channel.invokeMethod<bool>('testMode') ?? false;
    } catch (_) {}
    final installed = currentVersion;
    if (!testMode && installed.isNotEmpty && compareVersions(pending.update.version, installed) <= 0) {
      await _forget(removeId: pending.id);
      _clearDownloads();
      if (_state.phase == UpdatePhase.downloading || _state.phase == UpdatePhase.ready) _set(const UpdateState(UpdatePhase.idle));
      return;
    }
    await _tick(pending);
    if (_state.phase == UpdatePhase.downloading) _startPolling();
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      final pending = await _pending();
      if (pending == null) {
        _stopPolling();
        return;
      }
      await _tick(pending);
      if (_state.phase != UpdatePhase.downloading) _stopPolling();
    });
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  /// Reads the download manager's status once and moves to the matching state.
  Future<void> _tick(PendingDownload pending) async {
    if (_verifying) return;
    final update = pending.update;
    Map<String, Object?>? q;
    try {
      q = await _channel.invokeMapMethod<String, Object?>('query', {'id': pending.id});
    } catch (_) {
      return;
    }
    final status = (q?['status'] as String?) ?? 'missing';
    switch (phaseForDownload(status)) {
      case UpdatePhase.downloading:
        final done = (q?['downloaded'] as num?)?.toInt() ?? 0;
        final total = (q?['total'] as num?)?.toInt() ?? 0;
        final size = total > 0 ? total : update.sizeBytes;
        final progress = size > 0 ? (done / size).clamp(0.0, 1.0) : 0.0;
        _set(UpdateState(UpdatePhase.downloading, update: update, progress: progress));
      case UpdatePhase.ready:
        final path = q?['path'] as String?;
        if (path == null) {
          await _forget(removeId: pending.id);
          _set(UpdateState(UpdatePhase.error, update: update, message: 'The downloaded update is missing. Please try again.'));
          return;
        }
        if (_state.phase == UpdatePhase.ready && _state.file?.path == path) return;
        _verifying = true;
        try {
          final v = await _channel.invokeMapMethod<String, Object?>('verify', {'path': path});
          final size = (v?['size'] as num?)?.toInt() ?? -1;
          final sum = (v?['sha256'] as String?) ?? '';
          if (size < 0 || (update.sizeBytes > 0 && size != update.sizeBytes)) {
            await _forget(removeId: pending.id);
            _set(UpdateState(UpdatePhase.error, update: update, message: 'The download was incomplete. Please try again.'));
          } else if (update.sha256 != null && sum.toLowerCase() != update.sha256!.toLowerCase()) {
            await _forget(removeId: pending.id);
            _set(UpdateState(UpdatePhase.error, update: update, message: 'The downloaded update failed its integrity check and was discarded.'));
          } else {
            _set(UpdateState(UpdatePhase.ready, update: update, file: File(path), progress: 1));
          }
        } finally {
          _verifying = false;
        }
      case UpdatePhase.error:
        await _forget(removeId: pending.id);
        _set(UpdateState(UpdatePhase.error, update: update, message: 'Could not download the update. Check your connection and try again.'));
      default:
        // Removed from the notification shade or cleared: offer the update again.
        await _forget();
        _set(UpdateState(UpdatePhase.available, update: update));
    }
  }

  Future<void> cancel() async {
    final pending = await _pending();
    _stopPolling();
    await _forget(removeId: pending?.id);
    final update = _state.update ?? pending?.update;
    _set(update == null ? const UpdateState(UpdatePhase.idle) : UpdateState(UpdatePhase.available, update: update));
  }

  /// Open Android's installer for the verified APK. Asks for the install permission first if needed.
  Future<void> install() async {
    final file = _state.file;
    final update = _state.update;
    if (file == null || update == null) return;
    try {
      final allowed = await _channel.invokeMethod<bool>('canInstall') ?? false;
      if (!allowed) {
        await _channel.invokeMethod('openInstallSettings');
        _set(UpdateState(UpdatePhase.ready, update: update, file: file, progress: 1, needsPermission: true));
        return;
      }
      await _channel.invokeMethod('install', {'path': file.path});
      _set(UpdateState(UpdatePhase.ready, update: update, file: file, progress: 1));
    } on PlatformException catch (e) {
      _set(UpdateState(UpdatePhase.error, update: update, message: 'Could not open the installer: ${e.message ?? e.code}'));
    }
  }

  /// Hide this version until a newer one appears.
  Future<void> skip() async {
    final v = _state.update?.version;
    if (v != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kSkipped, v);
    }
    _set(const UpdateState(UpdatePhase.idle));
  }

  void dismiss() => _set(const UpdateState(UpdatePhase.idle));

  /// Removes APKs left in the old cache folder by earlier versions of this updater.
  void _clearOldCache() {
    unawaited(() async {
      try {
        final path = await _channel.invokeMethod<String>('updatesDir');
        if (path == null) return;
        for (final f in Directory(path).listSync()) {
          f.deleteSync(recursive: true);
        }
      } catch (_) {}
    }());
  }

  /// Removes downloaded APKs once the update is installed.
  void _clearDownloads() {
    unawaited(() async {
      try {
        final path = await _channel.invokeMethod<String>('downloadsDir');
        if (path == null) return;
        for (final f in Directory(path).listSync()) {
          f.deleteSync(recursive: true);
        }
      } catch (_) {}
    }());
  }
}

class _Failure implements Exception {
  const _Failure(this.message);
  final String message;
}
