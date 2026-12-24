import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/failure.dart';
import '../../core/theme.dart';
import 'icons.dart';
import 'problem.dart';
import 'widgets.dart';

const _links = MethodChannel('bmtc_live/links');

/// False when no app takes it.
Future<bool?> openLink(String url) => _links.invokeMethod<bool>('open', url);

/// The same for a web link that an app may claim. False without that app.
Future<bool?> openInApp(String url) => _links.invokeMethod<bool>('openApp', url);

/// Directions in Apple Maps: on foot from where you are, or by road from [from].
Future<bool?> openDirections(LatLon to, {LatLon? from}) => _links.invokeMethod<bool>(
      'open',
      Uri.https('maps.apple.com', '/', {
        'daddr': '${to.lat},${to.lon}',
        if (from != null) 'saddr': '${from.lat},${from.lon}',
        'dirflg': from == null ? 'w' : 'd',
      }).toString(),
    );

class DirectionsLink extends StatelessWidget {
  const DirectionsLink(this.to, {super.key, this.from});
  final LatLon to;
  final LatLon? from;
  @override
  Widget build(BuildContext context) => Tap(
        label: 'Directions',
        onTap: () async {
          Failure? f;
          try {
            if (await openDirections(to, from: from) == false) f = const Failure.of(FailureKind.unknown);
          } catch (e) {
            f = Failure.from(e);
          }
          if (f != null && context.mounted) showFailure(context, f, what: 'Could not open Maps');
        },
        child: const SizedBox(
          height: 44,
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: [
            AppIcon('loc', size: 16, color: AppColors.accent),
            ExcludeSemantics(child: Text('Directions', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.accent))),
          ]),
        ),
      );
}
