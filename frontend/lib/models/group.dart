class Group {
  final int id;
  final String name;
  final int createdBy;
  final DateTime createdAt;
  final String kind; // 'split' (Splitwise-style) or 'track' (just add up, nobody owes)

  bool get splits => kind != 'track';

  Group({
    required this.id,
    required this.name,
    required this.createdBy,
    required this.createdAt,
    this.kind = 'split',
  });

  factory Group.fromJson(Map<String, dynamic> json) {
    return Group(
      id: json['id'],
      name: json['name'],
      createdBy: json['created_by'],
      createdAt: DateTime.parse(json['created_at']),
      kind: json['kind'] ?? 'split',
    );
  }
}
