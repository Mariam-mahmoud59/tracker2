enum AttendanceMode { punchIn, quiz }

class AttendanceSessionModel {
  static const String collectionName = 'attendance_sessions';
  static const Duration sessionDuration = Duration(minutes: 2);

  final String id;
  final String classID;
  final String teacherID;
  final AttendanceMode mode;
  final double? latitude;
  final double? longitude;
  final double? radius;
  final DateTime startTime;
  final DateTime expiryTime;
  final String status;

  const AttendanceSessionModel({
    required this.id,
    required this.classID,
    required this.teacherID,
    required this.mode,
    required this.startTime,
    required this.expiryTime,
    required this.status,
    this.latitude,
    this.longitude,
    this.radius,
  });

  static String modeToValue(AttendanceMode mode) {
    switch (mode) {
      case AttendanceMode.punchIn:
        return 'punch_in';
      case AttendanceMode.quiz:
        return 'quiz';
    }
  }

  static AttendanceMode modeFromValue(Object? value) {
    switch (value) {
      case 'punch_in':
        return AttendanceMode.punchIn;
      case 'quiz':
        return AttendanceMode.quiz;
      default:
        throw FormatException('Unknown attendance mode: $value');
    }
  }

  Map<String, dynamic> toMap() => {
        'classID': classID,
        'teacherID': teacherID,
        'mode': modeToValue(mode),
        'latitude': latitude,
        'longitude': longitude,
        'radius': radius,
        'startTime': startTime.toUtc().toIso8601String(),
        'expiryTime': expiryTime.toUtc().toIso8601String(),
        'status': status,
      };

  factory AttendanceSessionModel.fromMap(
    String id,
    Map<String, dynamic> map,
  ) {
    return AttendanceSessionModel(
      id: id,
      classID: map['classID'] as String? ?? '',
      teacherID: map['teacherID'] as String? ?? '',
      mode: modeFromValue(map['mode']),
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      radius: (map['radius'] as num?)?.toDouble(),
      startTime: DateTime.parse(map['startTime'] as String).toUtc(),
      expiryTime: DateTime.parse(map['expiryTime'] as String).toUtc(),
      status: map['status'] as String? ?? 'closed',
    );
  }
}
