
class ClassModel {
  final String id;
  final String name;
  final String teacherID;
  final String joinCode;
  final DateTime createdAt;

  ClassModel({
    required this.id,
    required this.name,
    required this.teacherID,
    required this.joinCode,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'teacherID': teacherID,
      'joinCode': joinCode,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory ClassModel.fromMap(
    String id,
    Map<String, dynamic> map,
  ) {
    return ClassModel(
      id: id,
      name: map['name'] ?? '',
      teacherID: map['teacherID'] ?? '',
      joinCode: map['joinCode'] ?? '',
      createdAt: map['createdAt'] != null
          ? DateTime.parse(map['createdAt'])
          : DateTime.now(),
    );
  }
}
