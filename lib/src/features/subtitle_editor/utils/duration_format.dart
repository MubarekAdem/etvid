String formatTimestamp(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;

  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  final seconds = safe.inSeconds.remainder(60);

  if (hours > 0) {
    return '${_twoDigits(hours)}:${_twoDigits(minutes)}:${_twoDigits(seconds)}';
  }

  return '${_twoDigits(minutes)}:${_twoDigits(seconds)}';
}

String _twoDigits(int value) {
  return value.toString().padLeft(2, '0');
}
