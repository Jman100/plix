import '../models/plex_server.dart';

class LiveTvProgram {
  final String id;
  final String channelId;
  final String name;
  final String overview;
  final DateTime? startDate;
  final DateTime? endDate;

  const LiveTvProgram({
    required this.id,
    required this.channelId,
    required this.name,
    this.overview = '',
    this.startDate,
    this.endDate,
  });

  bool get isLiveNow {
    if (startDate == null || endDate == null) return false;
    final now = DateTime.now().toUtc();
    return !now.isBefore(startDate!.toUtc()) && now.isBefore(endDate!.toUtc());
  }

  double get progressFraction {
    if (startDate == null || endDate == null) return 0.0;
    final total = endDate!.difference(startDate!).inMilliseconds;
    if (total <= 0) return 0.0;
    final elapsed = DateTime.now().toUtc().difference(startDate!.toUtc()).inMilliseconds;
    return (elapsed / total).clamp(0.0, 1.0);
  }
}

class LiveTvChannel {
  final String id;
  final String name;
  final String number;
  final String imageUrl;
  final PlexServer server;
  final LiveTvProgram? currentProgram;

  const LiveTvChannel({
    required this.id,
    required this.name,
    this.number = '',
    this.imageUrl = '',
    required this.server,
    this.currentProgram,
  });

  String get displayLabel => number.isNotEmpty ? 'CH $number • $name' : name;
}
