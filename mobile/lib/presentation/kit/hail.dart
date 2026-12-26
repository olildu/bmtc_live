import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/hail.dart';
import '../../domain/repositories/journey_repository.dart';
import '../saved_cubit.dart';
import 'links.dart';
import 'widgets.dart';

/// Uber's app, or its site without the app.
List<String> uberLinks(HailOffer o) {
  String at(LatLon p, String name) => jsonEncode({'latitude': p.lat, 'longitude': p.lon, 'addressLine1': name});
  Map<String, String> ends(String which, LatLon p, String name) => {'$which[latitude]': '${p.lat}', '$which[longitude]': '${p.lon}', '$which[nickname]': name};
  return [
    Uri(scheme: 'uber', host: '', queryParameters: {'action': 'setPickup', ...ends('pickup', o.from, o.fromName), ...ends('dropoff', o.to, o.toName)}).toString(),
    Uri.https('m.uber.com', '/looking', {'pickup': at(o.from, o.fromName), 'drop[0]': at(o.to, o.toName)}).toString(),
  ];
}

/// Rapido's iPhone app takes no places from a link. Its search link opens with the cursor in the drop, so the drop is
/// copied to paste there. Outside India it only shows its home page. Without the app: its booking page, which takes both.
Future<void> _openRapido(BuildContext context, HailOffer o) async {
  await Clipboard.setData(ClipboardData(text: o.toName));
  try {
    if (await openLink('rapido://searchscreen') == true) return;
  } catch (_) {}
  try {
    if (await openInApp('https://rapido.onelink.me/Ewte/open') == true) return;
  } catch (_) {}
  if (context.mounted) await _open(context, [rapidoLink(o.from, o.to)], 'Rapido');
}

Future<void> _open(BuildContext context, List<String> links, String app) async {
  for (final l in links) {
    try {
      if (await openLink(l) == true) return;
    } catch (_) {}
  }
  if (context.mounted) toast(context, 'Could not open $app');
}

/// What it costs, from Rapido when it says so, and the apps to book it in.
class HailButtons extends StatefulWidget {
  const HailButtons(this.offer, {super.key});
  final HailOffer offer;
  @override
  State<HailButtons> createState() => _HailButtonsState();
}

class _HailButtonsState extends State<HailButtons> {
  HailPrice? _price;
  bool _asking = false;
  HailOffer get o => widget.offer;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(HailButtons old) {
    super.didUpdateWidget(old);
    if (old.offer.toName != o.toName || old.offer.part.kind != o.part.kind) _ask();
  }

  Future<void> _ask() async {
    _price = null;
    if (!sl.isRegistered<HailPrices>()) return;
    final offer = o;
    _asking = true;
    HailPrice? found;
    try {
      found = await sl<HailPrices>().now(offer.part.kind, offer.from, offer.to);
    } catch (_) {}
    // Far from any usual fare it is the price of another trip: the page took the places for others.
    // It is the price at this hour, also when the ride is later.
    final now = HailPart.over(offer.part.kind, offer.part.km * 1000 / hailDetour, DateTime.now());
    if (found != null && !sl<SavedCubit>().addHailPrice(now, (found.low + found.high) / 2)) found = null;
    if (!mounted || offer.toName != o.toName) return;
    setState(() {
      _asking = false;
      _price = found;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = o.part;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Text(
          _price == null
              ? '${p.fareText[0].toUpperCase()}${p.fareText.substring(1)}${_asking ? '. Asking Rapido.' : '. The app sets the price.'}'
              : '₹${_price!.low} to ₹${_price!.high} on Rapido now',
          style: _price == null ? T.meta : const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.live),
        ),
        Row(spacing: 8, children: [
          Expanded(child: BigButton('Rapido', small: true, onTap: () => _openRapido(context, o))),
          Expanded(child: BigButton('Uber', small: true, quiet: true, onTap: () => _open(context, uberLinks(o), 'Uber'))),
        ]),
        const Text('The drop is copied: paste it in Rapido. Check the pickup too.', style: T.meta),
      ]),
    );
  }
}
