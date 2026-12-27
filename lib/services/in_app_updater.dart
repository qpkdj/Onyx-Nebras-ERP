import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class _CancelledException implements Exception {
  const _CancelledException();
}

class AppUpdateInfo {
  final String appId;
  final String platform;
  final String versionName;
  final int buildNumber;
  final String downloadUrl;
  final String releaseNotes;
  final bool isMandatory;

  const AppUpdateInfo({
    required this.appId,
    required this.platform,
    required this.versionName,
    required this.buildNumber,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.isMandatory,
  });

  static int _toInt(dynamic value, [int fallback = 0]) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? fallback;
  }

  factory AppUpdateInfo.fromJson(Map<String, dynamic> j) {
    return AppUpdateInfo(
      appId: '${j['app_id'] ?? ''}'.trim(),
      platform: '${j['platform'] ?? ''}'.trim(),
      versionName: '${j['version_name'] ?? '1.0.0'}'.trim(),
      buildNumber: _toInt(j['build_number']),
      downloadUrl: '${j['download_url'] ?? ''}'.trim(),
      releaseNotes: '${j['release_notes'] ?? ''}'.trim(),
      isMandatory: j['is_mandatory'] == true,
    );
  }
}

class InAppUpdater {
  static const MethodChannel _channel = MethodChannel('onyx.nebras/updater');
  static bool _dialogVisible = false;

  static String get currentPlatformKey {
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    return '';
  }

  static Future<int> getCurrentBuildNumber() async {
    if (Platform.isAndroid) {
      try {
        final data = await _channel.invokeMapMethod<String, dynamic>(
          'getAppVersion',
        );
        final numVal = data?['buildNumber'];
        if (numVal is int) return numVal;
        if (numVal is num) return numVal.toInt();
      } on PlatformException {
        // Fallback to dart-define below
      } on MissingPluginException {
        // Fallback to dart-define below
      }
    }
    return const int.fromEnvironment('APP_BUILD_NUMBER', defaultValue: 0);
  }

  static Future<String> getCurrentVersionName() async {
    if (Platform.isAndroid) {
      try {
        final data = await _channel.invokeMapMethod<String, dynamic>(
          'getAppVersion',
        );
        final v = '${data?['versionName'] ?? ''}'.trim();
        if (v.isNotEmpty) return v;
      } on PlatformException {
        // Fallback to dart-define below
      } on MissingPluginException {
        // Fallback to dart-define below
      }
    }
    return const String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');
  }

  static Future<AppUpdateInfo?> fetchLatestRelease({
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String appId,
    String? platform,
  }) async {
    final base = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final anon = supabaseAnonKey.trim();
    final targetPlatform = (platform ?? currentPlatformKey).trim();
    if (base.isEmpty || anon.isEmpty || targetPlatform.isEmpty) return null;

    final encApp = Uri.encodeQueryComponent(appId.trim());
    final encPlatform = Uri.encodeQueryComponent(targetPlatform);
    final uri = Uri.parse(
      '$base/rest/v1/app_releases'
      '?select=app_id,platform,version_name,build_number,download_url,release_notes,is_mandatory'
      '&app_id=eq.$encApp'
      '&platform=eq.$encPlatform'
      '&is_active=eq.true'
      '&order=build_number.desc'
      '&limit=1',
    );

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('apikey', anon);
      req.headers.set('Authorization', 'Bearer $anon');
      req.headers.set('Accept', 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;

      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is List && decoded.isNotEmpty) {
        final first = decoded.first;
        if (first is Map) {
          final info = AppUpdateInfo.fromJson(
            Map<String, dynamic>.from(first),
          );
          if (info.downloadUrl.isNotEmpty && info.buildNumber > 0) {
            return info;
          }
        }
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
    return null;
  }

  static Future<void> checkAndShow(
    BuildContext context, {
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String appId,
    bool showUpToDateMessage = false,
  }) async {
    final platformKey = currentPlatformKey;
    if (platformKey.isEmpty || _dialogVisible) return;

    final currentBuild = await getCurrentBuildNumber();
    final currentVersion = await getCurrentVersionName();
    final latest = await fetchLatestRelease(
      supabaseUrl: supabaseUrl,
      supabaseAnonKey: supabaseAnonKey,
      appId: appId,
      platform: platformKey,
    );

    if (!context.mounted) return;

    if (latest == null) {
      if (showUpToDateMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تعذر فحص التحديثات حالياً. تأكد من الاتصال بالإنترنت.',
            ),
          ),
        );
      }
      return;
    }

    if (latest.buildNumber <= currentBuild) {
      if (showUpToDateMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'أنت تستخدم أحدث إصدار ($currentVersion - بناء $currentBuild).',
            ),
          ),
        );
      }
      return;
    }

    _dialogVisible = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !latest.isMandatory,
        builder: (_) => _InAppUpdateDialog(
          info: latest,
          currentVersion: currentVersion,
          currentBuild: currentBuild,
        ),
      );
    } finally {
      _dialogVisible = false;
    }
  }
}

class _InAppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;
  final String currentVersion;
  final int currentBuild;

  const _InAppUpdateDialog({
    required this.info,
    required this.currentVersion,
    required this.currentBuild,
  });

  @override
  State<_InAppUpdateDialog> createState() => _InAppUpdateDialogState();
}

class _InAppUpdateDialogState extends State<_InAppUpdateDialog> {
  static const Color _bg = Color(0xFF0B1220);
  static const Color _card = Color(0xFF131D31);
  static const Color _border = Color(0xFF28354E);
  static const Color _gold = Color(0xFFD4A64A);
  static const Color _goldLight = Color(0xFFF3D282);
  static const Color _teal = Color(0xFF2DD4BF);
  static const Color _textPrimary = Color(0xFFF1F5F9);
  static const Color _textMuted = Color(0xFF94A3B8);
  static const Color _danger = Color(0xFFEF4444);

  bool _downloading = false;
  bool _cancelled = false;
  bool _needsPermission = false;
  double? _progress;
  int _totalBytes = 0;
  String? _downloadedPath;
  String? _statusText;
  String? _errorText;
  HttpClient? _httpClient;

  @override
  void dispose() {
    _cancelled = true;
    _httpClient?.close(force: true);
    super.dispose();
  }

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  String _detectExtension(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    if (Platform.isAndroid) return '.apk';
    if (path.endsWith('.exe')) return '.exe';
    return '.zip';
  }

  Future<String> _prepareUpdateDir() async {
    if (Platform.isAndroid) {
      final dirPath = await InAppUpdater._channel.invokeMethod<String>(
        'getUpdateDir',
      );
      if (dirPath == null || dirPath.isEmpty) {
        throw Exception('تعذر الوصول إلى مجلد التحديثات المؤقت.');
      }
      return dirPath;
    }
    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}onyx_updates',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  bool _hasValidSignature(List<int> magic, String ext) {
    if (magic.length < 2) return false;
    if (ext == '.exe') {
      return magic[0] == 0x4D && magic[1] == 0x5A; // MZ
    }
    return magic[0] == 0x50 && magic[1] == 0x4B; // PK (APK / ZIP)
  }

  Future<void> _startDownloadAndInstall() async {
    if (_downloadedPath != null) {
      await _triggerInstall(_downloadedPath!);
      return;
    }

    final ext = _detectExtension(widget.info.downloadUrl);

    setState(() {
      _downloading = true;
      _cancelled = false;
      _needsPermission = false;
      _errorText = null;
      _progress = 0;
      _totalBytes = 0;
      _statusText = 'جارٍ تجهيز التنزيل...';
    });

    IOSink? sink;
    File? targetFile;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 25);
    _httpClient = client;

    try {
      final dirPath = await _prepareUpdateDir();
      final dir = Directory(dirPath);
      if (dir.existsSync()) {
        for (final entity in dir.listSync()) {
          if (entity is File) {
            final name = entity.path.toLowerCase();
            if (name.endsWith('.apk') ||
                name.endsWith('.zip') ||
                name.endsWith('.exe')) {
              try {
                entity.deleteSync();
              } catch (_) {}
            }
          }
        }
      }

      final req = await client.getUrl(Uri.parse(widget.info.downloadUrl));
      final res = await req.close().timeout(const Duration(seconds: 30));

      if (res.statusCode != 200) {
        throw Exception(
          'فشل تنزيل التحديث (HTTP ${res.statusCode}). تأكد أن رابط الملف عام ومباشر.',
        );
      }

      final total = res.contentLength > 0 ? res.contentLength : 0;
      final fileName =
          'update_${widget.info.appId}_${widget.info.platform}_${widget.info.buildNumber}$ext';
      targetFile = File('$dirPath${Platform.pathSeparator}$fileName');
      sink = targetFile.openWrite();

      var received = 0;
      final magic = <int>[];
      var lastUiUpdate = DateTime.now();

      await for (final chunk in res) {
        if (_cancelled) {
          throw const _CancelledException();
        }
        if (magic.length < 2) {
          for (final b in chunk) {
            magic.add(b);
            if (magic.length == 2) break;
          }
        }
        sink.add(chunk);
        received += chunk.length;

        final now = DateTime.now();
        if (mounted &&
            (now.difference(lastUiUpdate).inMilliseconds >= 100 ||
                (total > 0 && received >= total))) {
          lastUiUpdate = now;
          setState(() {
            _totalBytes = total;
            _progress = total > 0 ? (received / total).clamp(0.0, 1.0) : null;
            _statusText = total > 0
                ? 'تم تنزيل ${_formatMb(received)} من ${_formatMb(total)} ميجابايت'
                : 'تم تنزيل ${_formatMb(received)} ميجابايت';
          });
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (received < 1024 || !_hasValidSignature(magic, ext)) {
        if (targetFile.existsSync()) targetFile.deleteSync();
        throw Exception(
          'الملف الذي تم تنزيله غير صالح أو الرابط ليس مباشراً.',
        );
      }

      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = 1.0;
        _downloadedPath = targetFile!.path;
        _statusText = 'اكتمل التنزيل بنجاح، جارٍ بدء التحديث...';
      });

      await _triggerInstall(targetFile.path);
    } on _CancelledException {
      _cleanupPartial(sink, targetFile);
      if (mounted) {
        setState(() {
          _downloading = false;
          _statusText = null;
        });
      }
    } on SocketException {
      _cleanupPartial(sink, targetFile);
      _fail('انقطع الاتصال بالإنترنت أثناء تنزيل التحديث.');
    } on TimeoutException {
      _cleanupPartial(sink, targetFile);
      _fail('انتهت مهلة الاتصال بالسيرفر.');
    } catch (e) {
      _cleanupPartial(sink, targetFile);
      _fail('$e'.replaceFirst('Exception: ', ''));
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close(force: true);
      if (identical(_httpClient, client)) _httpClient = null;
    }
  }

  void _cleanupPartial(IOSink? sink, File? file) {
    try {
      sink?.close();
    } catch (_) {}
    try {
      if (file != null && file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _statusText = null;
      _errorText = message;
    });
  }

  Future<void> _triggerInstall(String packagePath) async {
    if (Platform.isAndroid) {
      try {
        final result = await InAppUpdater._channel.invokeMethod<String>(
          'installApk',
          {'path': packagePath},
        );
        if (!mounted) return;
        if (result == 'needs_permission') {
          setState(() {
            _needsPermission = true;
            _errorText = null;
            _statusText =
                'فعّل إذن «تثبيت التطبيقات غير المعروفة» لهذا التطبيق ثم اضغط «تثبيت الآن».';
          });
        } else {
          setState(() {
            _needsPermission = false;
            _statusText = 'اضغط «تحديث» في نافذة أندرويد لإكمال الترقية.';
          });
        }
      } on PlatformException catch (e) {
        _fail(e.message ?? 'تعذر تشغيل مثبت أندرويد.');
      }
      return;
    }

    if (Platform.isWindows) {
      await _applyWindowsUpdate(packagePath);
    }
  }

  bool _isDirectoryWritable(String dirPath) {
    try {
      final probe = File(
        '$dirPath${Platform.pathSeparator}.onyx_write_probe',
      );
      probe.writeAsStringSync('ok');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _applyWindowsUpdate(String packagePath) async {
    try {
      final exePath = Platform.resolvedExecutable;
      final appDir = File(exePath).parent.path;
      final updateDir = File(packagePath).parent.path;
      final kind = packagePath.toLowerCase().endsWith('.exe') ? 'exe' : 'zip';

      final jobFile = File(
        '$updateDir${Platform.pathSeparator}update_job.json',
      );
      final logFile = File(
        '$updateDir${Platform.pathSeparator}update_log.txt',
      );
      final scriptFile = File(
        '$updateDir${Platform.pathSeparator}apply_update.ps1',
      );

      final jobPayload = jsonEncode({
        'pid': pid,
        'packagePath': packagePath,
        'appDir': appDir,
        'exePath': exePath,
        'kind': kind,
        'logPath': logFile.path,
      });
      await jobFile.writeAsString(jobPayload, encoding: utf8);

      const psScript = r'''
param([string]$JobFile)
$ErrorActionPreference = 'Stop'

$job = Get-Content -LiteralPath $JobFile -Encoding UTF8 -Raw | ConvertFrom-Json
$targetPid = [int]$job.pid
$packagePath = [string]$job.packagePath
$appDir = [string]$job.appDir
$exePath = [string]$job.exePath
$kind = [string]$job.kind
$logPath = [string]$job.logPath

function Write-Log([string]$msg) {
  try {
    $line = "[{0}] {1}" -f (Get-Date -Format 's'), $msg
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
  } catch {}
}

Write-Log "Updater started. kind=$kind pid=$targetPid"

try {
  $proc = Get-Process -Id $targetPid -ErrorAction SilentlyContinue
  if ($proc) {
    $null = $proc.WaitForExit(20000)
    if (-not $proc.HasExited) {
      Write-Log "Process still running, forcing stop"
      Stop-Process -Id $targetPid -Force -ErrorAction SilentlyContinue
      Start-Sleep -Seconds 2
    }
  }
} catch {
  Write-Log "Wait error: $_"
}

Start-Sleep -Milliseconds 800

if ($kind -eq 'exe') {
  Write-Log "Launching installer: $packagePath"
  try {
    $p = Start-Process -FilePath $packagePath -Wait -PassThru
    Write-Log "Installer exit code: $($p.ExitCode)"
    $exeName = [IO.Path]::GetFileNameWithoutExtension($exePath)
    $running = Get-Process -Name $exeName -ErrorAction SilentlyContinue
    if (-not $running -and (Test-Path -LiteralPath $exePath)) {
      Start-Process -FilePath $exePath -WorkingDirectory $appDir
    }
  } catch {
    Write-Log "Installer error: $_"
  }
  exit 0
}

$stageDir = Join-Path (Split-Path -Parent $packagePath) 'extracted'
if (Test-Path -LiteralPath $stageDir) {
  Remove-Item -LiteralPath $stageDir -Recurse -Force
}
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

Write-Log "Extracting zip to $stageDir"
Expand-Archive -LiteralPath $packagePath -DestinationPath $stageDir -Force

$sourceRoot = $stageDir
$entries = @(Get-ChildItem -LiteralPath $stageDir -Force)
if ($entries.Count -eq 1 -and $entries[0].PSIsContainer) {
  $sourceRoot = $entries[0].FullName
}

$excludeExts = @('.db', '.sqlite', '.sqlite3', '.db-wal', '.db-shm', '.db-journal', '.bak')
$excludeDirs = @('backups', 'backup', 'user_data')

Get-ChildItem -LiteralPath $sourceRoot -Recurse -Force | ForEach-Object {
  $rel = $_.FullName.Substring($sourceRoot.Length).TrimStart('\', '/')
  if ([string]::IsNullOrWhiteSpace($rel)) { return }
  $parts = $rel -split '[\\/]'
  $topDir = $parts[0].ToLowerInvariant()
  if ($excludeDirs -contains $topDir) { return }

  $dest = Join-Path $appDir $rel
  if ($_.PSIsContainer) {
    if (-not (Test-Path -LiteralPath $dest)) {
      New-Item -ItemType Directory -Path $dest -Force | Out-Null
    }
  } else {
    $lowerName = $_.Name.ToLowerInvariant()
    foreach ($ext in $excludeExts) {
      if ($lowerName.EndsWith($ext)) {
        Write-Log "Skipped DB/backup file: $rel"
        return
      }
    }
    $destParent = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $destParent)) {
      New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    }
    Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
  }
}

Write-Log "Update completed. Relaunching: $exePath"
Start-Process -FilePath $exePath -WorkingDirectory $appDir
Start-Sleep -Seconds 2
Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $packagePath -Force -ErrorAction SilentlyContinue
''';

      await scriptFile.writeAsString(psScript, encoding: utf8);

      final needsElevation = kind == 'zip' && !_isDirectoryWritable(appDir);
      if (needsElevation) {
        final escPs1 = scriptFile.path.replaceAll("'", "''");
        final escJob = jobFile.path.replaceAll("'", "''");
        await Process.start(
          'powershell.exe',
          [
            '-NoProfile',
            '-ExecutionPolicy',
            'Bypass',
            '-WindowStyle',
            'Hidden',
            '-Command',
            "Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File','\"$escPs1\"','-JobFile','\"$escJob\"')",
          ],
          mode: ProcessStartMode.detached,
        );
      } else {
        await Process.start(
          'powershell.exe',
          [
            '-NoProfile',
            '-ExecutionPolicy',
            'Bypass',
            '-WindowStyle',
            'Hidden',
            '-File',
            scriptFile.path,
            '-JobFile',
            jobFile.path,
          ],
          mode: ProcessStartMode.detached,
        );
      }

      if (mounted) {
        setState(() {
          _statusText =
              'سيتم إغلاق النظام الآن وتطبيق التحديث وإعادة تشغيله تلقائياً...';
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      exit(0);
    } catch (e) {
      _fail('تعذر بدء التحديث التلقائي على ويندوز: $e');
    }
  }

  Future<void> _openPermissionSettings() async {
    try {
      await InAppUpdater._channel.invokeMethod('openInstallPermissionSettings');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.info.releaseNotes;
    final platformLabel = Platform.isWindows ? 'ويندوز' : 'أندرويد';

    return PopScope(
      canPop: !widget.info.isMandatory && !_downloading,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: _border),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0x28D4A64A),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.system_update_rounded,
                  color: _goldLight,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.info.isMandatory
                          ? 'تحديث إجباري متاح ($platformLabel)'
                          : 'تحديث جديد متاح ($platformLabel)',
                      style: const TextStyle(
                        color: _textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        '${widget.currentVersion} (#${widget.currentBuild})  →  ${widget.info.versionName} (#${widget.info.buildNumber})',
                        style: const TextStyle(
                          color: _teal,
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (notes.isNotEmpty) ...[
                  const Text(
                    'الجديد في هذا الإصدار:',
                    style: TextStyle(
                      color: _goldLight,
                      fontSize: 12.2,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _bg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border),
                    ),
                    child: Text(
                      notes,
                      style: const TextStyle(
                        color: _textPrimary,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_downloading || _progress != null) ...[
                  LinearProgressIndicator(
                    value: _progress,
                    minHeight: 7,
                    color: _gold,
                    backgroundColor: _bg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  const SizedBox(height: 6),
                  if (_totalBytes > 0 && _progress != null)
                    Text(
                      '${(_progress! * 100).round()}%',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: _goldLight,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                ],
                if (_statusText != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _statusText!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: _textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
                if (_errorText != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: const Color(0x24EF4444),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0x73EF4444)),
                    ),
                    child: Text(
                      _errorText!,
                      style: const TextStyle(color: _danger, fontSize: 12),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (_downloading)
              TextButton(
                onPressed: () {
                  _cancelled = true;
                  _httpClient?.close(force: true);
                },
                child: const Text('إلغاء التنزيل'),
              )
            else ...[
              if (!widget.info.isMandatory)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('لاحقاً'),
                ),
              if (_needsPermission && Platform.isAndroid)
                OutlinedButton.icon(
                  onPressed: _openPermissionSettings,
                  icon: const Icon(Icons.settings_rounded, size: 17),
                  label: const Text('فتح إذن التثبيت'),
                ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: Colors.black,
                ),
                onPressed: _startDownloadAndInstall,
                icon: Icon(
                  _downloadedPath != null
                      ? Icons.install_mobile_rounded
                      : Icons.download_rounded,
                  size: 18,
                ),
                label: Text(
                  _downloadedPath != null
                      ? (Platform.isWindows ? 'تطبيق وإعادة التشغيل' : 'تثبيت الآن')
                      : 'تحديث الآن',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
