abstract class LocationRepository {
  Future<({double lat, double lon})?> current();
}
