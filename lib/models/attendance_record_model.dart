import 'package:cloud_firestore/cloud_firestore.dart';

class AttendanceRecordModel {
  static const String collectionName = 'attendance_records';

  final String id;
  final String sessionID;
  final String studentID;
  final DateTime? timestamp;
  final double? latitude;
  final double? longitude;
  final double? distance;
  final String status;
  final int? quizScore;
  final String? classID;

  const AttendanceRecordModel({
    required this.id,
    required this.sessionID,
    required this.studentID,
    required this.status,
    this.timestamp,
    this.latitude,
    this.longitude,
    this.distance,
    this.quizScore,
    this.classID,
  });

  Map<String, dynamic> toMap() => {
    'sessionID': sessionID,
    'studentID': studentID,
    'timestamp': timestamp == null
        ? null
        : Timestamp.fromDate(timestamp!.toUtc()),
    'latitude': latitude,
    'longitude': longitude,
    'distance': distance,
    'status': status,
    'quizScore': quizScore,
    if (classID != null) 'classID': classID,
  };

  factory AttendanceRecordModel.fromMap(String id, Map<String, dynamic> map) {
    final timestamp = map['timestamp'];
    return AttendanceRecordModel(
      id: id,
      sessionID: map['sessionID'] as String? ?? '',
      studentID: map['studentID'] as String? ?? '',
      timestamp: _dateTimeFromFirestore(timestamp),
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      distance: (map['distance'] as num?)?.toDouble(),
      status: map['status'] as String? ?? 'absent',
      quizScore: (map['quizScore'] as num?)?.toInt(),
      classID: map['classID'] as String?,
    );
  }

  static DateTime? _dateTimeFromFirestore(Object? value) {
    if (value is Timestamp) {
      return value.toDate().toUtc();
    }
    if (value is DateTime) {
      return value.toUtc();
    }
    if (value is String) {
      return DateTime.parse(value).toUtc();
    }
    if (value == null) {
      return null;
    }
    throw FormatException('Unsupported attendance record timestamp: $value');
  }
}
