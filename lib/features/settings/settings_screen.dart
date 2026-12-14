import 'package:material_ui/material_ui.dart';

import '../../core/theme/tokens.dart';
import '../../ui/primitives.dart';
import '../update/update_controller.dart';
import '../update/update_views.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.updates});

  final UpdateController? updates;

  @override
  Widget build(BuildContext context) {
    final t = HrnTokens.of(context);
    final u = updates;
    return Scaffold(
      backgroundColor: t.surface,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            SizedBox(
              height: Hrn.target + 8,
              child: Row(
                children: [
                  HrnIconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Settings',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: t.ink, letterSpacing: -0.3),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                'UPDATES',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: t.muted, letterSpacing: 1),
              ),
            ),
            if (u != null)
              UpdatesSection(updates: u)
            else
              Text('Updates are not available in this build.', style: TextStyle(fontSize: 13, color: t.muted)),
          ],
        ),
      ),
    );
  }
}
