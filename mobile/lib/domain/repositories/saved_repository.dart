import '../entities/saved.dart';

abstract class SavedRepository {
  Future<Saved> load();
  Future<void> save(Saved s);
}
