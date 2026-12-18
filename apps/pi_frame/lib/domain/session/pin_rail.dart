/// One mark of the pin rail: a user prompt, or a pinned final answer, on the session's current branch
/// (PCP spec 4.7).
class PinRailMark {
  final String entryId;

  /// `user` or `assistant`.
  final String role;

  /// The message's index among the branch's user and assistant messages.
  final int position;
  final String excerpt;
  final int? timestamp;
  final bool pinned;

  const PinRailMark({
    required this.entryId,
    required this.role,
    required this.position,
    required this.excerpt,
    this.timestamp,
    required this.pinned,
  });

  /// A mark from its JSON form, or null when it has no entry id.
  static PinRailMark? tryParse(Object? json) {
    if (json is! Map) return null;
    final entryId = json['entryId'];
    if (entryId is! String || entryId.isEmpty) return null;
    return PinRailMark(
      entryId: entryId,
      role: json['role'] == 'assistant' ? 'assistant' : 'user',
      position: (json['position'] as num?)?.toInt() ?? 0,
      excerpt: json['excerpt']?.toString() ?? '',
      timestamp: (json['timestamp'] as num?)?.toInt(),
      pinned: json['pinned'] == true,
    );
  }
}

/// A session's pin rail: its pinned messages and the marks of its prompts, which the daemon keeps (ADR 0031).
class PinRail {
  /// The number of user and assistant messages on the session's current branch.
  final int messageCount;
  final List<PinRailMark> marks;

  const PinRail({required this.messageCount, required this.marks});

  static const empty = PinRail(messageCount: 0, marks: []);

  /// The rail of a `session.getPins` result or a `session.pinsChanged` payload.
  factory PinRail.fromJson(Map<String, dynamic> json) => PinRail(
    messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
    marks: [for (final mark in (json['marks'] as List<dynamic>? ?? const [])) ?PinRailMark.tryParse(mark)],
  );

  /// Whether the message with [entryId] is pinned.
  bool isPinned(String entryId) => marks.any((mark) => mark.pinned && mark.entryId == entryId);
}

/// One drawn tick of the pin rail: one mark, or several consecutive marks when the rail has more marks than room.
class PinRailTick {
  /// Distance of the tick's centre from the top of the track.
  final double offset;

  /// The merged marks, top to bottom.
  final List<PinRailMark> marks;

  const PinRailTick({required this.offset, required this.marks});

  /// Bright when any merged message is pinned.
  bool get pinned => marks.any((mark) => mark.pinned);

  /// The mark a click or Enter jumps to: the first pinned one, else the first.
  PinRailMark get primary => marks.firstWhere((mark) => mark.pinned, orElse: () => marks.first);

  /// Whether the tick holds the message with [entryId].
  bool holds(String entryId) => marks.any((mark) => mark.entryId == entryId);
}

/// Lays the marks out in branch order as a compact column centred in a track [trackHeight] tall, one tick every
/// [pitch]. When more marks than fit, consecutive marks share a tick, so the column fills the track and no mark is
/// dropped. A tick's place depends only on its order, never on message lengths or the scroll position.
List<PinRailTick> layoutPinRail(PinRail rail, {required double trackHeight, required double pitch}) {
  if (rail.marks.isEmpty || trackHeight <= 0 || pitch <= 0) return const [];
  final marks = [...rail.marks]..sort((a, b) => a.position.compareTo(b.position));
  final capacity = (trackHeight / pitch).floor().clamp(1, marks.length);
  final top = (trackHeight - capacity * pitch) / 2;
  return [
    for (var i = 0; i < capacity; i++)
      PinRailTick(
        offset: top + (i + 0.5) * pitch,
        marks: marks.sublist(i * marks.length ~/ capacity, (i + 1) * marks.length ~/ capacity),
      ),
  ];
}
