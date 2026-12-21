class Group {
  final int id;
  final String name;
  final int createdBy;
  final DateTime createdAt;
  final String kind; // 'split' (Splitwise-style) or 'track' (just add up, nobody owes)
  final String description; // "Flat 4B, rent and bills"; '' when none

  bool get splits => kind != 'track';

  Group({
    required this.id,
    required this.name,
    required this.createdBy,
    required this.createdAt,
    this.kind = 'split',
    this.description = '',
  });

  factory Group.fromJson(Map<String, dynamic> json) {
    return Group(
      id: json['id'],
      name: json['name'],
      createdBy: json['created_by'],
      createdAt: DateTime.parse(json['created_at']),
      kind: json['kind'] ?? 'split',
      description: json['description'] ?? '',
    );
  }
}
