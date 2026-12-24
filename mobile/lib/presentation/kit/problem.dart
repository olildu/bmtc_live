import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../access.dart';
import '../shell/nav.dart';
import 'widgets.dart';

/// [what] could not be done, said when the reason is not known.
String _title(Failure f, String? what) => f.kind == FailureKind.unknown ? what ?? f.title : f.title;

/// A failure in place of the content.
class Problem extends StatelessWidget {
  const Problem(this.failure, {super.key, this.what, this.body, this.onRetry, this.more = const []});
  final Failure failure;
  final String? what, body;
  final VoidCallback? onRetry;

  /// Other ways forward from this screen.
  final List<Widget> more;

  @override
  Widget build(BuildContext context) {
    final settings = failure.fix == Fix.settings;
    return Empty(_title(failure, what), body ?? failure.message, actions: [
      if (settings) const BigButton('Open Settings', onTap: openSettings),
      ...more,
      if (onRetry != null && failure.fix != Fix.none) BigButton('Try again', quiet: settings || more.isNotEmpty, onTap: onRetry),
    ]);
  }
}

/// A failure above content that is still worth showing.
class Notice extends StatelessWidget {
  const Notice(this.failure, {super.key, this.what, this.body, this.onRetry, this.actions = const []});
  final Failure failure;
  final String? what, body;
  final VoidCallback? onRetry;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      if (failure.fix == Fix.settings) const BigButton('Open Settings', quiet: true, small: true, onTap: openSettings),
      if (onRetry != null && failure.fix == Fix.retry) BigButton('Try again', quiet: true, small: true, onTap: onRetry),
      ...actions,
    ];
    return AppCard(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_title(failure, what), style: T.item),
          const SizedBox(height: 3),
          Text(body ?? failure.message, style: T.meta),
          if (buttons.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: buttons),
          ],
        ]),
      ),
    ]);
  }
}

/// A failure of something the user tapped: a toast, or a sheet when there is somewhere to go to put it right.
void showFailure(BuildContext context, Failure f, {String? what}) {
  switch (f.fix) {
    case Fix.none:
      toast(context, f.message);
    case Fix.retry:
      toast(context, '${_title(f, what)}. Try again.');
    case Fix.settings || Fix.tracking:
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_title(f, what), style: T.title),
              const SizedBox(height: 8),
              Text(f.message, style: T.soft),
              const SizedBox(height: 16),
              BigButton(f.fix == Fix.settings ? 'Open Settings' : 'Go to Tracking', onTap: () {
                Navigator.of(ctx).pop();
                f.fix == Fix.settings ? openSettings() : sl<Nav>().go(AppTab.tracking);
              }),
              const SizedBox(height: 10),
              BigButton('Not now', quiet: true, onTap: () => Navigator.of(ctx).pop()),
            ]),
          ),
        ),
      );
  }
}
