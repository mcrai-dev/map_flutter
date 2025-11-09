import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'dart:async';
import 'dart:math' as math;

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Trajet Tracker',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue)),
      home: const TrackingHomePage(),
    );
  }
}

class TrackingHomePage extends StatefulWidget {
  const TrackingHomePage({super.key});

  @override
  State<TrackingHomePage> createState() => _TrackingHomePageState();
}

class _TrackingHomePageState extends State<TrackingHomePage> {
  final MapController _mapController = MapController();
  final List<LatLng> _path = [];
  StreamSubscription<Position>? _sub;
  StreamSubscription<CompassEvent>? _compassSub;
  LatLng? _current;
  bool _tracking = false;
  bool _paused = false;
  double? _headingDeg; // 0..360
  // Material Icons.navigation points approximately to north-east by default (~45°),
  // apply an offset so that heading=0 (north) renders with the tip up.
  static const double _iconNorthOffsetDeg = -45.0;
  bool _followHeading = false; // rotate map according to heading

  void _applyHeading(double h) {
    // normalize 0..360
    final hh = ((h % 360) + 360) % 360;
    setState(() => _headingDeg = hh);
    if (_followHeading) {
      // FlutterMap rotation is in radians, positive clockwise; to align map with heading
      // (so that device heading points to top), rotate map by -heading degrees.
      _mapController.rotate(-hh * math.pi / 180);
    }
  }

  @override
  void initState() {
    super.initState();
    _ensurePermissions();
    // Subscribe to compass for heading fallback when GPS heading is unavailable
    _compassSub = FlutterCompass.events?.listen((e) {
      final h = e.heading;
      if (h != null && !h.isNaN) {
        _applyHeading(h);
      }
    });
  }

  Future<void> _ensurePermissions() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      // Do not block; user can enable later. Keep default center.
      return;
    }
    final status = await Permission.locationWhenInUse.request();
    if (!status.isGranted) return;

    // Try last known quickly to avoid long wait on emulator
    final last = await Geolocator.getLastKnownPosition();
    if (last != null) {
      setState(() => _current = LatLng(last.latitude, last.longitude));
    }
    try {
      final pos = await Geolocator.getCurrentPosition(
        timeLimit: const Duration(seconds: 5),
      );
      setState(() => _current = LatLng(pos.latitude, pos.longitude));
    } catch (_) {
      // Timeout or failure: keep last known or default
    }
  }

  void _start() async {
    final status = await Permission.locationWhenInUse.status;
    if (!status.isGranted) {
      await _ensurePermissions();
    }
    await _sub?.cancel();
    setState(() {
      _tracking = true;
      _paused = false;
      _path.clear();
    });
    _sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
      ),
    ).listen((pos) {
      final p = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _current = p;
        if (_tracking && !_paused) {
          _path.add(p);
        }
        // Prefer GPS heading when provided (Geolocator heading is a double degrees)
        if (pos.heading >= 0) {
          _applyHeading(pos.heading);
        }
      });
      if (_path.length == 1) {
        _mapController.move(p, 16);
      }
    });
  }

  void _pauseResume() {
    if (!_tracking) return;
    setState(() => _paused = !_paused);
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    setState(() {
      _tracking = false;
      _paused = false;
    });
  }

  void _recenter() {
    if (_current != null) {
      _mapController.move(_current!, 16);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _compassSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final center = _current ?? const LatLng(48.8566, 2.3522);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trajet Tracker (POC)'),
        actions: [
          IconButton(
            tooltip: _followHeading ? 'Désactiver rotation carte' : 'Activer rotation carte',
            icon: Icon(_followHeading ? Icons.explore : Icons.explore_off),
            onPressed: () {
              setState(() => _followHeading = !_followHeading);
              // When enabling, immediately apply current heading to map
              if (_followHeading && _headingDeg != null) {
                _mapController.rotate(-_headingDeg! * math.pi / 180);
              }
              // When disabling, reset map rotation to north-up
              if (!_followHeading) {
                _mapController.rotate(0);
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: center,
              initialZoom: 13,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.testmappy.trajet_tracker',
              ),
              if (_path.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    Polyline(points: _path, strokeWidth: 5, color: Colors.blue),
                  ],
                ),
              if (_current != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: _current!,
                      width: 40,
                      height: 40,
                      child: Transform.rotate(
                        angle: (((_followHeading ? 0 : (_headingDeg ?? 0)) + _iconNorthOffsetDeg) * math.pi / 180),
                        // map is north-up; positive angle rotates clockwise in Flutter
                        child: const Icon(Icons.navigation, color: Colors.red, size: 36),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start'),
                ),
                ElevatedButton.icon(
                  onPressed: _tracking ? _pauseResume : null,
                  icon: Icon(_paused ? Icons.play_circle : Icons.pause_circle),
                  label: Text(_paused ? 'Resume' : 'Pause'),
                ),
                ElevatedButton.icon(
                  onPressed: _tracking ? _stop : null,
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop'),
                ),
              ],
            ),
          ),
          Positioned(
            right: 16,
            bottom: 90,
            child: FloatingActionButton(
              onPressed: _recenter,
              mini: true,
              child: const Icon(Icons.my_location),
            ),
          ),
        ],
      ),
    );
  }
}
