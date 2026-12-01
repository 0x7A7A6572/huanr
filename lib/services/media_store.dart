import 'dart:io';

import 'package:image_picker/image_picker.dart';

import 'android_bridge.dart';

/// 本地媒体存储：把相册选中的图片复制进应用私有目录，
/// 卡片里统一用 `huanri-media://文件名` 引用（避免绝对路径失效）。
class MediaStore {
  MediaStore._();

  static const String scheme = 'huanri-media://';
  static final ImagePicker _picker = ImagePicker();
  static String? _mediaDir;
  static final Map<String, File?> _cache = <String, File?>{};

  static Future<Directory> _dir() async {
    final String? cached = _mediaDir;
    if (cached != null) return Directory(cached);
    final String statePath = await AndroidBridge().appStatePath();
    final Directory dir = Directory('${File(statePath).parent.path}/media');
    if (!await dir.exists()) await dir.create(recursive: true);
    _mediaDir = dir.path;
    return dir;
  }

  /// 从相册选一张图片，保存到私有目录，返回 `huanri-media://文件名`。
  static Future<String?> pickImage() async {
    final XFile? picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (picked == null) return null;
    final Directory dir = await _dir();
    final String name = 'img_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final File target = File('${dir.path}/$name');
    await File(picked.path).copy(target.path);
    _cache['$scheme$name'] = target;
    return '$scheme$name';
  }

  /// 从相册选一个视频，保存到私有目录，返回 `huanri-media://文件名`。
  static Future<String?> pickVideo() async {
    final XFile? picked = await _picker.pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(minutes: 3),
    );
    if (picked == null) return null;
    final Directory dir = await _dir();
    final String name = 'vid_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final File target = File('${dir.path}/$name');
    await File(picked.path).copy(target.path);
    return '$scheme$name';
  }

  /// 从系统文件选择器选一个音频（原生实现），返回 `huanri-media://文件名`。
  static Future<String?> pickAudio() async {
    final String? name = await AndroidBridge().pickAudioFile();
    if (name == null || name.isEmpty) return null;
    return '$scheme$name';
  }

  /// 解析 `huanri-media://文件名` 对应的本地文件。
  static Future<File?> fileOf(String uri) async {
    if (!uri.startsWith(scheme)) return null;
    final File? cached = _cache[uri];
    if (cached != null) return cached;
    final Directory dir = await _dir();
    final File file = File('${dir.path}/${uri.substring(scheme.length)}');
    final File? result = await file.exists() ? file : null;
    _cache[uri] = result;
    return result;
  }

  /// 是否是本地媒体引用。
  static bool isLocal(String uri) => uri.startsWith(scheme);
}
