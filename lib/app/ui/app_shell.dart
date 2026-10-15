/// Every screen's skeleton (docs/design.md §4): content, the safety rail
/// (Arm + Stop), and the navigation bar.
library;

import 'package:flutter/material.dart';

import '../output/arm_controller.dart';
import 'safety_rail.dart';

class ShellTab {
  final String label;
  final IconData icon;
  final Widget page;
  const ShellTab(this.label, this.icon, this.page);
}

class AppShell extends StatefulWidget {
  final ArmController arm;
  final List<ShellTab> tabs;

  /// Stops all output (player and live) and disarms.
  final VoidCallback onStop;

  /// Lets other code switch tabs (e.g. Library → Player after opening).
  final ValueNotifier<int>? tab;

  const AppShell({
    super.key,
    required this.arm,
    required this.tabs,
    required this.onStop,
    this.tab,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final ValueNotifier<int> _tab = widget.tab ?? ValueNotifier(0);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: _tab,
      builder: (context, index, _) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: IndexedStack(
            index: index,
            children: [for (final t in widget.tabs) t.page],
          ),
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(),
            SafetyRail(arm: widget.arm, onStop: widget.onStop),
            NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => _tab.value = i,
              destinations: [
                for (final t in widget.tabs)
                  NavigationDestination(
                    key: Key('tab${t.label}'),
                    icon: Icon(t.icon),
                    label: t.label,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
