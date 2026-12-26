import '../../domain/repositories/location_repository.dart';
import '../datasources/location_device.dart';

class LocationRepositoryImpl implements LocationRepository {
  final LocationDevice device;
  LocationRepositoryImpl(this.device);

  @override
  Future<({double lat, double lon})?> current() async {
    final p = await device.current();
    return p == null ? null : (lat: p.latitude, lon: p.longitude);
  }
}
