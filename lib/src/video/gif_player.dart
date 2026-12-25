import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:stickers/src/video/gif_transcoder.dart';

/// Plays a part of a GIF in a loop. Notifies its listeners when there is a new frame, and when it's paused or moved.
class GifPlayer extends ChangeNotifier {
  GifPlayer(this.path, GifInfo info, {@visibleForTesting Stopwatch? stopwatch})
    : _durations = info.frameDurations,
      _end = info.duration,
      _sinceTick = stopwatch ?? Stopwatch() {
    _open();
  }

  /// Frames are kept to not decode them each time, up to this size in total.
  static const _maxCacheBytes = 96 << 20;

  /// Waiting for frames that follow faster would skip some of them if the app takes long to draw.
  static const _minWait = Duration(milliseconds: 50);

  final String path;
  final List<Duration> _durations;

  /// Only runs when the next frame is due, as the whole app is drawn each time it ticks. [_timer] starts it.
  late final _ticker = Ticker((_) => _onTick());
  Timer? _timer;

  /// Null if the time until the next tick doesn't count.
  Duration? _lastTick;

  /// The time since [_lastTick], to know it between two ticks.
  final Stopwatch _sinceTick;

  /// The [speed] since [_lastTick].
  double _lastSpeed = 1;

  Duration _position = Duration.zero;
  Duration _start = Duration.zero;
  Duration _end;
  bool _isPlaying = true;
  bool _isDisposed = false;

  ui.Codec? _codec;

  /// The frame that is decoded next, as it's only possible one after the other.
  int _nextIndex = 0;
  bool _isDecoding = false;

  final _cache = <int, ui.Image>{};
  int _cacheBytes = 0;

  ui.Image? _image;
  int? _shownIndex;

  /// How much faster than normal it's played.
  double get speed => _speed;
  double _speed = 1;

  set speed(double value) {
    _speed = value;
    _wake();
  }

  /// The frame to show. It belongs to this, and is only valid until listeners are notified again.
  ui.Image? get image => _image;

  Duration get position => _position;

  bool get isPlaying => _isPlaying;

  set isPlaying(bool value) {
    _addTimeSinceTick();
    _isPlaying = value;
    _restartClock();
    notifyListeners();
  }

  void setRange(Duration start, Duration end) {
    _start = start;
    _end = end;
    _wake();
  }

  void seek(Duration position) {
    _position = position;
    _restartClock();
    _update();
    notifyListeners();
  }

  Future<void> _open() async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(await File(path).readAsBytes());
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final codec = await descriptor.instantiateCodec();
      // With a single frame, the codec still needs the descriptor to decode it, and would crash the app.
      if (codec.frameCount > 1) descriptor.dispose();
      buffer.dispose();
      if (_isDisposed) return codec.dispose();
      _codec = codec;
      _wake();
      _update();
    } catch (e) {
      debugPrint("Couldn't play $path: $e");
    }
  }

  void _wake() {
    _timer?.cancel();
    if (!_isPlaying || _codec == null) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _restartClock() {
    _lastTick = null;
    _wake();
  }

  /// Moves [position] to where it is now, but not beyond the shown frame.
  void _addTimeSinceTick() {
    if (_lastTick == null || _codec == null || _shownIndex != _target) return;
    final position = _position + _sinceTick.elapsed * _lastSpeed;
    final last = _endOf(_indexAt(_position)) - const Duration(microseconds: 1);
    final limited = position < last ? position : last;
    if (limited > _position) _position = limited;
  }

  void _onTick() {
    if (_codec == null) return _ticker.stop();
    // Not the time of the ticker, which is stopped between frames.
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    final passed = (now - (_lastTick ?? now)) * _lastSpeed;
    _lastTick = now;
    _sinceTick
      ..reset()
      ..start();
    _lastSpeed = speed;
    // Waits for the current frame, which takes longer to decode after jumping to the start.
    if (_shownIndex != _target) return;
    final position = _position + passed;
    _position = position >= _end || position < _start ? _start : position;
    _update();
    if (_shownIndex != _target) return;
    final index = _indexAt(_position);
    if (_durations[index] * (1 / speed) < _minWait) return;
    _ticker.stop();
    _timer = Timer((_endOf(index) - _position) * (1 / speed), _wake);
  }

  /// When the frame at [index] is replaced by another one.
  Duration _endOf(int index) {
    final end = _durations.take(index + 1).fold(Duration.zero, (sum, duration) => sum + duration);
    return end < _end ? end : _end;
  }

  /// The frame to show. The codec can have less than expected if the file is damaged.
  int? get _target => _codec == null ? null : _indexAt(_position) % _codec!.frameCount;

  int _indexAt(Duration position) {
    var end = Duration.zero;
    for (final (i, duration) in _durations.indexed) {
      end += duration;
      if (position < end) return i;
    }
    return _durations.length - 1;
  }

  /// Shows the frame at [position].
  Future<void> _update() async {
    final codec = _codec;
    if (_isDecoding || codec == null) return;
    _isDecoding = true;
    try {
      while (!_isDisposed) {
        final target = _target!; // It can change while decoding.
        if (target == _shownIndex) break;
        final cached = _cache[target];
        if (cached != null) {
          _show(target, cached.clone());
          continue;
        }
        final frame = await codec.getNextFrame();
        final index = _nextIndex;
        _nextIndex = (index + 1) % codec.frameCount;
        if (_isDisposed) {
          frame.image.dispose();
          break;
        }
        _addToCache(index, frame.image);
        index == target ? _show(index, frame.image) : frame.image.dispose();
      }
    } catch (e) {
      debugPrint("Couldn't decode $path: $e");
      _codec = null;
      codec.dispose();
    } finally {
      _isDecoding = false;
      if (_isDisposed) _codec?.dispose();
    }
  }

  void _addToCache(int index, ui.Image image) {
    final bytes = image.width * image.height * 4;
    final first = _indexAt(_start), last = _indexAt(_end);
    bool isSelected(int index) => index >= first && index <= last;
    if (!isSelected(index) || _cache.containsKey(index)) return;
    if (_cacheBytes + bytes > _maxCacheBytes) {
      _cache.removeWhere((index, image) {
        if (isSelected(index)) return false;
        image.dispose();
        _cacheBytes -= bytes;
        return true;
      });
      if (_cacheBytes + bytes > _maxCacheBytes) return;
    }
    _cache[index] = image.clone();
    _cacheBytes += bytes;
  }

  void _show(int index, ui.Image image) {
    final previous = _image;
    _image = image;
    _shownIndex = index;
    notifyListeners();
    previous?.dispose();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _timer?.cancel();
    _ticker.dispose();
    _image?.dispose();
    for (final image in _cache.values) {
      image.dispose();
    }
    if (!_isDecoding) _codec?.dispose();
    super.dispose();
  }
}
