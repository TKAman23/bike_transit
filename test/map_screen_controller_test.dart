import 'dart:async';

import 'package:bike_transit/models/bike_parking.dart';
import 'package:bike_transit/models/place.dart';
import 'package:bike_transit/models/trip_record.dart';
import 'package:bike_transit/models/user_preferences.dart';
import 'package:bike_transit/services/location_service.dart';
import 'package:bike_transit/services/places_service.dart';
import 'package:bike_transit/services/route_planner.dart';
import 'package:bike_transit/state/map_screen_controller.dart';
import 'package:bike_transit/state/user_data_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class _FakeUserData implements UserDataController {
  @override
  UserPreferences sessionPrefs = UserPreferences.defaults;

  @override
  List<Place> recentPlaces = [];

  @override
  List<BikeParkingSpot> parking = [];

  @override
  List<GradeBucket> learnedBuckets = [];

  @override
  bool loaded = false;

  @override
  bool isNewUser = false;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DeferredLocation extends LocationService {
  _DeferredLocation(this.permission);

  final Future<LocationAccess> permission;

  @override
  Future<LocationAccess> ensurePermission() => permission;
}

class _DeferredPlaces extends PlacesService {
  _DeferredPlaces(this.predictions);

  final Future<List<PlaceSuggestion>> predictions;

  @override
  Future<List<PlaceSuggestion>> autocomplete(String input, {LatLng? near}) =>
      predictions;
}

class _DeferredPlanner extends RoutePlanner {
  _DeferredPlanner(this.result);

  final Future<PlanResult> result;

  @override
  Future<PlanResult> plan({
    required Place origin,
    required Place destination,
    required UserPreferences prefs,
    List<BikeParkingSpot> parking = const [],
    List<GradeBucket> learnedBuckets = const [],
    DateTime? now,
  }) => result;
}

void main() {
  test('init ignores a permission result after disposal', () async {
    final permission = Completer<LocationAccess>();
    final controller = MapScreenController(
      userData: _FakeUserData(),
      location: _DeferredLocation(permission.future),
    );

    final initialized = controller.init();
    controller.dispose();
    permission.complete(LocationAccess.granted);

    await expectLater(initialized, completes);
  });

  test('suggestions do not emit errors after disposal', () async {
    final predictions = Completer<List<PlaceSuggestion>>();
    final controller = MapScreenController(
      userData: _FakeUserData(),
      places: _DeferredPlaces(predictions.future),
    );

    final result = controller.suggestions('Seattle');
    controller.dispose();
    predictions.completeError(Exception('request failed'));

    await expectLater(result, completion(isEmpty));
  });

  test('route results are ignored after disposal', () async {
    final result = Completer<PlanResult>();
    final controller =
        MapScreenController(
            userData: _FakeUserData(),
            planner: _DeferredPlanner(result.future),
          )
          ..departure = const Place(
            name: 'Start',
            location: LatLng(47.6, -122.3),
          )
          ..destination = const Place(
            name: 'End',
            location: LatLng(47.61, -122.3),
          );

    final planning = controller.plan();
    controller.dispose();
    result.complete(const PlanResult([]));

    await expectLater(planning, completes);
  });
}
