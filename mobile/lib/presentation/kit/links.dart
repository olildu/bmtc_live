import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'icons.dart';
import 'widgets.dart';

const _links = MethodChannel('bmtc_live/links');

/// Directions in Apple Maps: on foot from where you are, or by road from [from].
Future<void> openDirections(LatLon to, {LatLon? from}) => _links.invokeMethod<bool>(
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
        onTap: () => openDirections(to, from: from),
        child: const SizedBox(
          height: 44,
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: [
            AppIcon('loc', size: 16, color: AppColors.accent),
            Text('Directions', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.accent)),
          ]),
        ),
      );
}
