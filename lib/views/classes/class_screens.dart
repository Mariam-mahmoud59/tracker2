
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../../viewmodels/class_viewmodel.dart';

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
                Navigator.pop(
                  dialogContext,
                  controller.text.trim(),
                );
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
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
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
            child: StreamBuilder<
                QuerySnapshot<Map<String, dynamic>>>(
              stream: viewModel.teacherClasses,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('Could not load classes.'),
                  );
                }

                if (snapshot.connectionState ==
                    ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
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

                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.menu_book),
                        ),
                        title: Text(data['name'] ?? 'Unnamed Class'),
                        subtitle: Text(
                          'Join Code: ${data['joinCode'] ?? 'N/A'}',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.copy),
                          onPressed: () {
                            final code = data['joinCode'] ?? '';
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Join Code: $code'),
                              ),
                            );
                          },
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

// ================= STUDENT SCREEN =================

class StudentClassesScreen extends StatelessWidget {
  const StudentClassesScreen({super.key});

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
                Navigator.pop(
                  dialogContext,
                  controller.text.trim(),
                );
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
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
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
            child: StreamBuilder<
                QuerySnapshot<Map<String, dynamic>>>(
              stream: viewModel.studentEnrollments,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('Could not load your classes.'),
                  );
                }

                if (snapshot.connectionState ==
                    ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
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
                        leading: const CircleAvatar(
                          child: Icon(Icons.school),
                        ),
                        title: Text(
                          data['className'] ?? 'Joined Class',
                        ),
                        subtitle: Text(
                          'Class ID: ${data['classID'] ?? ''}',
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
