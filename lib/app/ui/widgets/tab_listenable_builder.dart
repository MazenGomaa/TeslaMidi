import 'package:flutter/widgets.dart';

/// A [ListenableBuilder] for a page inside a tab: while the tab is hidden
/// ([TickerMode] off, set by the app shell) changes are only noted, and one
/// rebuild follows when the tab is shown again. The player notifies 10 times
/// a second while playing; hidden tabs no longer rebuild with it (review
/// 2026-10-19 §3).
class TabListenableBuilder extends StatefulWidget {
  final Listenable listenable;
  final WidgetBuilder builder;

  const TabListenableBuilder({
    super.key,
    required this.listenable,
    required this.builder,
  });

  @override
  State<TabListenableBuilder> createState() => _TabListenableBuilderState();
}

class _TabListenableBuilderState extends State<TabListenableBuilder> {
  bool _stale = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(TabListenableBuilder old) {
    super.didUpdateWidget(old);
    if (!identical(old.listenable, widget.listenable)) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    if (_visible && _stale) _stale = false; // this rebuild catches up
  }

  void _changed() {
    if (!mounted) return;
    if (_visible) {
      setState(() {});
    } else {
      _stale = true;
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
