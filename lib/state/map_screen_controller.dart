import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:bike_transit/models/place.dart';
import 'package:bike_transit/models/route_option.dart';
import 'package:bike_transit/models/user_preferences.dart';
import 'package:bike_transit/services/api_client.dart';
import 'package:bike_transit/services/location_service.dart';
import 'package:bike_transit/services/places_service.dart';
import 'package:bike_transit/services/route_planner.dart';
import 'package:bike_transit/state/user_data_controller.dart';

enum EndpointField { departure, destination, parking }

enum SheetSegment { route, options }

/// Sheet extent targets requested by state changes (SHEET-5).
enum SheetTarget { max, home, routes, min }

/// State for the map screen: endpoints, the active search field, route list,
/// selection and navigation mode. Widgets render this; they never call APIs.
class MapScreenController extends ChangeNotifier {
  MapScreenController({
    required this.userData,
    RoutePlanner? planner,
    PlacesService? places,
    LocationService? location,
  }) : _places = places ?? PlacesService(),
       location = location ?? LocationService() {
    _planner = planner ?? RoutePlanner(places: _places);
    _lastPrefs = userData.sessionPrefs;
    userData.addListener(_onUserData);
  }

  final UserDataController userData;
  final PlacesService _places;
  final LocationService location;
  late final RoutePlanner _planner;

  Place? departure;
  Place? destination;
  EndpointField activeField = EndpointField.destination;
  SheetSegment segment = SheetSegment.route;
  List<RouteOption> routes = [];
  List<String> notices = [];
  int? expandedIndex;
  bool loading = false;
  String? routeError;
  RouteOption? navRoute;
  LocationAccess? locationAccess;

  bool _appliedNewUser = false;
  bool _disposed = false;
  late UserPreferences _lastPrefs;
  Timer? _replanDebounce;
  int _planGeneration = 0;

  final _sheetTargets = StreamController<SheetTarget>.broadcast();
  final _searchFocus = StreamController<EndpointField>.broadcast();
  final _messages = StreamController<String>.broadcast();

  Stream<SheetTarget> get sheetTargets => _sheetTargets.stream;
  Stream<EndpointField> get searchFocusRequests => _searchFocus.stream;
  Stream<String> get messages => _messages.stream;

  bool get navigating => navRoute != null;
  UserPreferences get prefs => userData.sessionPrefs;
  RouteOption? get expandedRoute =>
      expandedIndex == null || expandedIndex! >= routes.length
      ? null
      : routes[expandedIndex!];

  Future<void> init() async {
    if (_disposed) return;
    _onUserData();
    final access = await location.ensurePermission();
    if (_disposed) return;
    locationAccess = access;
    _notifyIfAlive();
    if (!_disposed && locationAccess == LocationAccess.granted) {
      await location.current();
    }
  }

  void _onUserData() {
    if (_disposed) return;
    // New user: open on Options at full height once we know (SHEET-4/9).
    if (userData.loaded && !_appliedNewUser) {
      _appliedNewUser = true;
      if (userData.isNewUser && destination == null) {
        segment = SheetSegment.options;
        _emitSheetTarget(SheetTarget.max);
        _notifyIfAlive();
      }
    }
    // OPT-4: session preference changes re-rank suggestions immediately.
    if (userData.sessionPrefs != _lastPrefs) {
      final onlyUnits =
          userData.sessionPrefs.copyWith(units: _lastPrefs.units) == _lastPrefs;
      _lastPrefs = userData.sessionPrefs;
      if (!onlyUnits && destination != null && !navigating) {
        _replanDebounce?.cancel();
        _replanDebounce = Timer(const Duration(milliseconds: 700), () {
          if (!_disposed) plan();
        });
      }
      _notifyIfAlive();
    }
  }

  // ---- Search ----

  Place get currentLocationPlace => Place(
    name: 'Your location',
    location: location.lastKnown ?? const LatLng(0, 0),
    isCurrentLocation: true,
  );

  Future<List<PlaceSuggestion>> suggestions(String query) async {
    if (_disposed) return [];
    final q = query.trim().toLowerCase();
    final out = <PlaceSuggestion>[];
    if (activeField == EndpointField.departure && location.lastKnown != null) {
      out.add(
        PlaceSuggestion(
          primaryText: 'Your location',
          kind: SuggestionKind.currentLocation,
          place: currentLocationPlace,
        ),
      );
    }
    final recent = userData.recentPlaces
        .where(
          (p) =>
              q.isEmpty ||
              p.name.toLowerCase().contains(q) ||
              (p.address?.toLowerCase().contains(q) ?? false),
        )
        .take(q.isEmpty ? 6 : 3);
    for (final p in recent) {
      out.add(
        PlaceSuggestion(
          primaryText: p.name,
          secondaryText: p.address,
          place: p,
          kind: SuggestionKind.recent,
        ),
      );
    }
    if (q.isEmpty) return out;
    out.add(
      PlaceSuggestion(
        primaryText: query.trim(),
        secondaryText: 'Search this address',
        kind: SuggestionKind.typed,
      ),
    );
    try {
      final predictions = await _places.autocomplete(
        query,
        near: location.lastKnown,
      );
      if (_disposed) return [];
      out.addAll(predictions);
    } on ApiException catch (e) {
      if (_disposed) return [];
      _emitMessage('Place search failed: ${e.message}');
    } catch (e) {
      if (_disposed) return [];
      _emitMessage('Place search failed. Check your connection.');
    }
    return out;
  }

  Future<void> chooseSuggestion(PlaceSuggestion s) async {
    if (_disposed) return;
    try {
      final place = switch (s.kind) {
        SuggestionKind.currentLocation => await _freshCurrentLocation(),
        SuggestionKind.recent => s.place,
        SuggestionKind.typed => await _places.geocode(s.primaryText),
        SuggestionKind.prediction => await _places.details(s.placeId!),
      };
      if (_disposed) return;
      if (place == null) {
        _emitMessage('No address found for "${s.primaryText}".');
        return;
      }
      await selectPlace(place);
    } catch (e) {
      if (!_disposed) _emitMessage('Could not load that place: $e');
    }
  }

  Future<Place?> _freshCurrentLocation() async {
    if (_disposed) return null;
    final here = await location.current();
    if (_disposed) return null;
    if (here == null) {
      _emitMessage('Location unavailable. Allow location access to use it.');
      return null;
    }
    return currentLocationPlace;
  }

  /// Applies a chosen place to the active field (SRCH-3, ENDPT-3).
  Future<void> selectPlace(Place place) async {
    if (_disposed) return;
    final field = activeField;
    activeField = EndpointField.destination;
    if (field == EndpointField.parking) {
      final err = await userData.addParking(place.name, place.location);
      if (_disposed) return;
      _emitMessage(err ?? 'Saved bike parking at ${place.name}.');
      segment = SheetSegment.options;
      _notifyIfAlive();
      return;
    }
    if (field == EndpointField.departure) {
      departure = place;
    } else {
      destination = place;
      if (departure == null || departure!.isCurrentLocation) {
        departure = await _freshCurrentLocation();
        if (_disposed) return;
      }
    }
    unawaited(userData.rememberPlace(place));
    segment = SheetSegment.route;
    _emitSheetTarget(SheetTarget.routes);
    _notifyIfAlive();
    await plan();
  }

  Future<void> dropPin(LatLng point) async {
    if (_disposed || navigating) return;
    final place = await _places.reverseGeocode(point);
    if (_disposed) return;
    await selectPlace(place);
  }

  void focusEndpoint(EndpointField field) {
    if (_disposed) return;
    activeField = field;
    _notifyIfAlive();
    if (!_disposed) _searchFocus.add(field);
  }

  void cancelActiveField() {
    if (_disposed || activeField == EndpointField.destination) return;
    activeField = EndpointField.destination;
    _notifyIfAlive();
  }

  void swapEndpoints() {
    if (_disposed || departure == null || destination == null) return;
    final d = departure;
    departure = destination;
    destination = d;
    _notifyIfAlive();
    plan();
  }

  void clearDestination() {
    if (_disposed) return;
    _planGeneration++;
    destination = null;
    routes = [];
    notices = [];
    expandedIndex = null;
    routeError = null;
    loading = false;
    _emitSheetTarget(SheetTarget.home);
    _notifyIfAlive();
  }

  // ---- Routes ----

  Future<void> plan() async {
    if (_disposed) return;
    final from = departure, to = destination;
    if (to == null) return;
    if (from == null) {
      routeError = locationAccess == LocationAccess.granted
          ? 'Waiting for your location. Choose a departure to continue.'
          : 'Location access is off. Tap the departure button to choose a start.';
      routes = [];
      _notifyIfAlive();
      return;
    }
    final generation = ++_planGeneration;
    loading = true;
    routeError = null;
    _notifyIfAlive();
    if (_disposed || generation != _planGeneration) return;
    try {
      final result = await _planner.plan(
        origin: from,
        destination: to,
        prefs: userData.sessionPrefs,
        parking: userData.parking,
        learnedBuckets: userData.learnedBuckets,
      );
      if (_disposed || generation != _planGeneration) return;
      routes = result.routes;
      notices = result.notices;
      expandedIndex = null;
      routeError = routes.isEmpty
          ? 'No routes found between these places.'
          : null;
    } on ApiException catch (e) {
      if (_disposed || generation != _planGeneration) return;
      routes = [];
      routeError = e.isConfiguration
          ? 'Routing is not configured: ${e.message}'
          : 'Could not get routes: ${e.message}';
    } catch (e) {
      if (_disposed || generation != _planGeneration) return;
      routes = [];
      routeError = 'Could not get routes. Check your connection and try again.';
      debugPrint('plan failed: $e');
    }
    if (_disposed || generation != _planGeneration) return;
    loading = false;
    _notifyIfAlive();
  }

  void toggleRoute(int index) {
    if (_disposed) return;
    expandedIndex = expandedIndex == index ? null : index;
    _notifyIfAlive();
  }

  void setSegment(SheetSegment s) {
    if (_disposed || segment == s) return;
    segment = s;
    if (s == SheetSegment.route) cancelActiveField();
    _notifyIfAlive();
  }

  // ---- Navigation mode ----

  void startNavigation(int index) {
    if (_disposed) return;
    expandedIndex = index;
    navRoute = routes[index];
    segment = SheetSegment.route;
    _emitSheetTarget(SheetTarget.min);
    _notifyIfAlive();
  }

  /// Leaves en-route mode. A finished trip returns to the home map (NAV-12).
  void stopNavigation({required bool finished}) {
    if (_disposed) return;
    navRoute = null;
    if (finished) {
      clearDestination();
    } else {
      _emitSheetTarget(SheetTarget.routes);
      _notifyIfAlive();
    }
  }

  void notify(String message) => _emitMessage(message);

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  void _emitMessage(String message) {
    if (!_disposed) _messages.add(message);
  }

  void _emitSheetTarget(SheetTarget target) {
    if (!_disposed) _sheetTargets.add(target);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _planGeneration++;
    _replanDebounce?.cancel();
    userData.removeListener(_onUserData);
    _sheetTargets.close();
    _searchFocus.close();
    _messages.close();
    super.dispose();
  }
}
