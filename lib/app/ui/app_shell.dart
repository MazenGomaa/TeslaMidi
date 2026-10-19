/// Every screen's skeleton (docs/design.md §4).
///
/// [AppFrame] wraps the whole navigator, so the safety rail (Arm + Stop) and
/// the output warning stay visible above every page, pushed pages
/// included (screens.md: Stop on every screen that can produce output).
/// [AppShell] is the tab page with the navigation bar.
library;

import 'package:flutter/material.dart';

import '../output/arm_controller.dart';
import 'safety_rail.dart';
import 'theme.dart';

class AppFrame extends StatelessWidget {
  final ArmController arm;
  final VoidCallback onStop;
  final Widget child;

  /// Shows a warning strip while it returns a text (forced sample rate or a
  /// custom pulse shape, music-and-profiles.md §4).
  final Listenable? warningSource;
  final String? Function()? warning;

  const AppFrame({
    super.key,
    required this.arm,
    required this.onStop,
    required this.child,
    this.warningSource,
    this.warning,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Tokens.panel,
      child: ListenableBuilder(
        listenable: warningSource ?? arm,
        builder: (context, _) {
          final text = warning?.call();
          final mq = MediaQuery.of(context);
          return Column(
            children: [
              if (text != null)
                Container(
                  key: const Key('shellWarning'),
                  width: double.infinity,
                  color: Tokens.control,
                  padding: EdgeInsets.fromLTRB(16, mq.padding.top + 6, 16, 6),
                  child: Text(
                    text,
                    style: const TextStyle(color: Tokens.hazard, fontSize: 13),
                  ),
                ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: text != null,
                  removeBottom: true,
                  child: child,
                ),
              ),
              const Divider(),
              Padding(
                padding: EdgeInsets.only(bottom: mq.padding.bottom),
                child: SafetyRail(arm: arm, onStop: onStop),
              ),
            ],
          );
        },
      ),
    );
  }
}

class ShellTab {
  final String label;
  final IconData icon;
  final Widget page;
  const ShellTab(this.label, this.icon, this.page);
}

class AppShell extends StatefulWidget {
  final List<ShellTab> tabs;

  /// Lets other code switch tabs (e.g. Library → Player after opening).
  final ValueNotifier<int>? tab;

  const AppShell({super.key, required this.tabs, this.tab});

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
            // Hidden tabs: tickers muted and no rebuilds (TabListenableBuilder).
            children: [
              for (final (i, t) in widget.tabs.indexed)
                TickerMode(enabled: i == index, child: t.page),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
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
      ),
    );
  }
}
