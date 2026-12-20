import '../logic/metro_logic.dart';

abstract class MetroRepository {
  Future<MetroNetwork> load();
}
