import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../../models/attendance_session_model.dart';
import '../../models/quiz_model.dart';
import '../../viewmodels/attendance_viewmodel.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/class_viewmodel.dart';
import '../../widgets/animated_success_check.dart';
import 'quiz_attempt_dialog.dart';
import 'quiz_setup_dialog.dart';
import 'teacher_attendance_dashboard.dart';

// ================= TEACHER SCREEN =================

class TeacherClassesScreen extends StatelessWidget {
  const TeacherClassesScreen({super.key});

  Future<void> _showCreateClassDialog(BuildContext context) async {
    final controller = TextEditingController();

    final className = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Create New Class'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'Class Name',
              hintText: 'Enter class name',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );

    controller.dispose();

    if (className == null || className.trim().isEmpty) return;
    if (!context.mounted) return;

    final viewModel = context.read<ClassViewModel>();
    final success = await viewModel.createClass(className);

    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Class created successfully!'
              : viewModel.errorMessage ?? 'Could not create class.',
        ),
      ),
    );
  }

  Future<void> _showStartSessionDialog(
    BuildContext context, {
    required String classID,
    required String className,
  }) async {
    var selectedMode = AttendanceMode.punchIn;
    var selectedRadius = 100.0;
    List<QuizQuestionDraft> selectedQuizQuestions = const [];
    String selectedQuizTopic = '';
    final canGenerateWithAi =
        context.read<AuthViewModel>().currentUser?.role == 'teacher';

    final selection =
        await showDialog<
          ({
            AttendanceMode mode,
            double radius,
            List<QuizQuestionDraft> quizQuestions,
          })
        >(
          context: context,
          builder: (dialogContext) {
            return StatefulBuilder(
              builder: (context, setDialogState) {
                return AlertDialog(
                  title: Text('Start attendance for $className'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      RadioListTile<AttendanceMode>(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Punch In (Mode 1)'),
                        value: AttendanceMode.punchIn,
                        groupValue: selectedMode,
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => selectedMode = value);
                          }
                        },
                      ),
                      RadioListTile<AttendanceMode>(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Quiz (Mode 2)'),
                        value: AttendanceMode.quiz,
                        groupValue: selectedMode,
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => selectedMode = value);
                          }
                        },
                      ),
                      if (selectedMode == AttendanceMode.punchIn) ...[
                        const SizedBox(height: 8),
                        Text('Allowed radius: ${selectedRadius.round()} m'),
                        Slider(
                          min: 25,
                          max: 500,
                          divisions: 19,
                          label: '${selectedRadius.round()} m',
                          value: selectedRadius,
                          onChanged: (value) {
                            setDialogState(() => selectedRadius = value);
                          },
                        ),
                      ],
                      if (selectedMode == AttendanceMode.quiz) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final result = await showDialog<QuizSetupResult>(
                              context: context,
                              builder: (_) => QuizSetupDialog(
                                initialQuestions: selectedQuizQuestions,
                                initialTopic: selectedQuizTopic,
                                allowAiGeneration: canGenerateWithAi,
                              ),
                            );
                            if (result != null) {
                              setDialogState(() {
                                selectedQuizQuestions = result.questions;
                                selectedQuizTopic = result.topic;
                              });
                            }
                          },
                          icon: const Icon(Icons.quiz_outlined),
                          label: Text(
                            selectedQuizQuestions.isEmpty
                                ? 'Set up 5 questions'
                                : 'Review 5 configured questions',
                          ),
                        ),
                        Text(
                          selectedQuizQuestions.isEmpty
                              ? 'Configure and review all 5 questions before starting.'
                              : '5 questions are ready.',
                        ),
                      ],
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      onPressed:
                          selectedMode == AttendanceMode.quiz &&
                              selectedQuizQuestions.length != 5
                          ? null
                          : () => Navigator.pop(dialogContext, (
                              mode: selectedMode,
                              radius: selectedRadius,
                              quizQuestions: selectedQuizQuestions,
                            )),
                      child: const Text('Start Session'),
                    ),
                  ],
                );
              },
            );
          },
        );

    if (selection == null || !context.mounted) return;

    final attendanceViewModel = context.read<AttendanceViewModel>();
    final success = await attendanceViewModel.createSession(
      classID: classID,
      mode: selection.mode,
      radius: selection.radius,
      quizQuestions: selection.quizQuestions,
    );

    if (!context.mounted) return;

    if (!success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            attendanceViewModel.errorMessage ?? 'Could not start session.',
          ),
        ),
      );
      return;
    }

    final session = attendanceViewModel.createdSession;
    if (session == null) return;

    final modeLabel = session.mode == AttendanceMode.punchIn
        ? 'Punch In (Mode 1)'
        : 'Quiz (Mode 2)';
    final expiryTime = TimeOfDay.fromDateTime(session.expiryTime.toLocal());

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final summary =
            'Class: $className\n'
            'Mode: $modeLabel\n'
            '${session.mode == AttendanceMode.punchIn ? 'Radius: ${session.radius?.round() ?? selection.radius.round()} m' : 'Quiz: 5 questions'}\n'
            'Valid for 2 minutes. Expires at ${expiryTime.format(dialogContext)}';
        return AlertDialog(
          title: const Text('Attendance session started'),
          content: Text(summary),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<ClassViewModel>();
    final attendanceViewModel = context.watch<AttendanceViewModel>();

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'My Classes',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text('Create and manage your classes.'),
          const SizedBox(height: 20),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: viewModel.isLoading
                  ? null
                  : () => _showCreateClassDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Create New Class'),
            ),
          ),

          const SizedBox(height: 20),

          if (viewModel.isLoading)
            const Center(child: CircularProgressIndicator()),

          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: viewModel.teacherClasses,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('Could not load classes.'));
                }

                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                final classes = snapshot.data?.docs ?? [];

                if (classes.isEmpty) {
                  return const Center(
                    child: Text('You have not created any classes yet.'),
                  );
                }

                return ListView.builder(
                  itemCount: classes.length,
                  itemBuilder: (context, index) {
                    final data = classes[index].data();

                    final className = data['name'] ?? 'Unnamed Class';
                    return Card(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListTile(
                            leading: const CircleAvatar(
                              child: Icon(Icons.menu_book),
                            ),
                            title: Text(className),
                            subtitle: Text(
                              'Join Code: ${data['joinCode'] ?? 'N/A'}',
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.copy),
                              onPressed: () {
                                final code = data['joinCode'] ?? '';
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Join Code: $code')),
                                );
                              },
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed:
                                        viewModel.isLoading ||
                                            attendanceViewModel.isLoading
                                        ? null
                                        : () => _showStartSessionDialog(
                                            context,
                                            classID: classes[index].id,
                                            className: className,
                                          ),
                                    icon: attendanceViewModel.isLoading
                                        ? const SizedBox.square(
                                            dimension: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.how_to_reg),
                                    label: Text(
                                      attendanceViewModel.isLoading
                                          ? 'Starting session...'
                                          : 'Start Attendance Session',
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.analytics_outlined),
                                    label: const Text('Attendance Dashboard'),
                                    onPressed: () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            TeacherAttendanceDashboard(
                                              classID: classes[index].id,
                                              className: className,
                                            ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ================= STUDENT SCREEN =================

class StudentClassesScreen extends StatelessWidget {
  const StudentClassesScreen({super.key});

  Future<void> _showQuizAttemptDialog(
    BuildContext context,
    AttendanceSessionModel session,
  ) async {
    final attendanceViewModel = context.read<AttendanceViewModel>();
    final generation = await attendanceViewModel.openQuizAttempt(session);
    if (generation == null || !context.mounted) return;

    try {
      await showDialog<void>(
        context: context,
        builder: (_) => const QuizAttemptDialog(),
      );
    } finally {
      await attendanceViewModel.closeQuizAttempt(generation);
    }
  }

  Future<void> _showAttendanceSessions(
    BuildContext context,
    String classID,
  ) async {
    final attendanceViewModel = context.read<AttendanceViewModel>();
    final watchGeneration = await attendanceViewModel
        .watchStudentAttendanceSessionsForClass(classID);
    if (watchGeneration == null || !context.mounted) return;

    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Available Attendance Sessions'),
          content: Consumer<AttendanceViewModel>(
            builder: (context, viewModel, _) {
              if (viewModel.isLoadingStudentSessions) {
                return const SizedBox(
                  height: 72,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (viewModel.studentSessionsError != null) {
                return Text(
                  'Could not load attendance sessions: '
                  '${viewModel.studentSessionsError}',
                );
              }
              if (viewModel.studentSessions.isEmpty) {
                return const Text(
                  'There are no active attendance sessions for this class.',
                );
              }

              return SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: viewModel.studentSessions.map((session) {
                    final expiry = TimeOfDay.fromDateTime(
                      session.expiryTime.toLocal(),
                    ).format(context);
                    final alreadyRecorded = viewModel.isAttendanceRecorded(
                      session.id,
                    );
                    final punchInRejected = viewModel.isPunchInRejected(
                      session.id,
                    );
                    final showProgress =
                        viewModel.isPunching &&
                        viewModel.punchInMessageSessionID == session.id;
                    final isPunchIn = session.mode == AttendanceMode.punchIn;
                    final isLoadingQuiz =
                        viewModel.isLoadingQuiz &&
                        viewModel.quizSessionID == session.id;

                    final hasMessage =
                        viewModel.punchInMessage != null &&
                        viewModel.punchInMessageSessionID == session.id;
                    final isRecorded = alreadyRecorded && !punchInRejected;
                    final isRejected = alreadyRecorded && punchInRejected;
                    final statusColor = isRejected
                        ? Theme.of(context).colorScheme.error
                        : isRecorded
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary;

                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut,
                      margin: const EdgeInsets.only(bottom: 4),
                      decoration: BoxDecoration(
                        color: alreadyRecorded
                            ? statusColor.withValues(alpha: 0.07)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              isPunchIn
                                  ? Icons.location_on_outlined
                                  : Icons.quiz_outlined,
                            ),
                            title: Text(isPunchIn ? 'GPS Punch In' : 'Quiz'),
                            subtitle: Text('Expires at $expiry'),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(left: 40, bottom: 8),
                            child: SizedBox(
                              width: double.infinity,
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 250),
                                switchInCurve: Curves.easeOut,
                                switchOutCurve: Curves.easeIn,
                                child: showProgress || isLoadingQuiz
                                    ? const Center(
                                        key: ValueKey('session-progress'),
                                        child: SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                      )
                                    : ElevatedButton.icon(
                                        key: ValueKey(
                                          'session-action-${session.id}-'
                                          '$isRecorded-$isRejected',
                                        ),
                                        onPressed: isPunchIn
                                            ? (viewModel.isPunching ||
                                                      alreadyRecorded
                                                  ? null
                                                  : () => viewModel.punchIn(
                                                      session,
                                                    ))
                                            : (isLoadingQuiz
                                                  ? null
                                                  : () =>
                                                        _showQuizAttemptDialog(
                                                          context,
                                                          session,
                                                        )),
                                        icon: isPunchIn && isRecorded
                                            ? const AnimatedSuccessCheck(
                                                size: 18,
                                              )
                                            : Icon(
                                                isPunchIn
                                                    ? alreadyRecorded
                                                          ? punchInRejected
                                                                ? Icons
                                                                      .block_outlined
                                                                : Icons
                                                                      .check_circle_outline
                                                          : Icons
                                                                .location_searching
                                                    : Icons.play_arrow,
                                              ),
                                        label: Text(
                                          isPunchIn
                                              ? alreadyRecorded
                                                    ? punchInRejected
                                                          ? 'Punch In Rejected'
                                                          : 'Attendance Recorded'
                                                    : 'Punch In'
                                              : 'Start Quiz',
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                            child: hasMessage
                                ? Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(
                                      viewModel.punchInMessage!,
                                      style: TextStyle(
                                        color: isRecorded
                                            ? Colors.green.shade700
                                            : Theme.of(
                                                context,
                                              ).colorScheme.error,
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          const Divider(height: 1),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } finally {
      await attendanceViewModel.stopWatchingStudentSessions(watchGeneration);
    }
  }

  Future<void> _showJoinClassDialog(BuildContext context) async {
    final controller = TextEditingController();

    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Join a Class'),
          content: TextField(
            controller: controller,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Class Join Code',
              hintText: 'Enter the 6-character code',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('Join'),
            ),
          ],
        );
      },
    );

    controller.dispose();

    if (code == null || code.trim().isEmpty) return;
    if (!context.mounted) return;

    final viewModel = context.read<ClassViewModel>();
    final success = await viewModel.joinClass(code);

    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'You joined the class successfully!'
              : viewModel.errorMessage ?? 'Could not join class.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<ClassViewModel>();

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'My Classes',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text('Join your classes using a code.'),
          const SizedBox(height: 20),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: viewModel.isLoading
                  ? null
                  : () => _showJoinClassDialog(context),
              icon: const Icon(Icons.group_add),
              label: const Text('Join a Class'),
            ),
          ),

          const SizedBox(height: 20),

          if (viewModel.isLoading)
            const Center(child: CircularProgressIndicator()),

          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: viewModel.studentEnrollments,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('Could not load your classes.'),
                  );
                }

                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                final enrollments = snapshot.data?.docs ?? [];

                if (enrollments.isEmpty) {
                  return const Center(
                    child: Text('You have not joined any classes yet.'),
                  );
                }

                return ListView.builder(
                  itemCount: enrollments.length,
                  itemBuilder: (context, index) {
                    final data = enrollments[index].data();

                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.school)),
                        title: Text(data['className'] ?? 'Joined Class'),
                        subtitle: Text('Class ID: ${data['classID'] ?? ''}'),
                        trailing: IconButton(
                          tooltip: 'View attendance sessions',
                          icon: const Icon(Icons.event_available),
                          onPressed:
                              (data['classID'] as String?)?.isNotEmpty == true
                              ? () => _showAttendanceSessions(
                                  context,
                                  data['classID'] as String,
                                )
                              : null,
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
