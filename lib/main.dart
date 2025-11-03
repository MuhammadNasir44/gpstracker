import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'GPS Changer',
      theme: ThemeData(
        // This is the theme of your application.
        //
        // TRY THIS: Try running your application with "flutter run". You'll see
        // the application has a purple toolbar. Then, without quitting the app,
        // try changing the seedColor in the colorScheme below to Colors.green
        // and then invoke "hot reload" (save your changes or press the "hot
        // reload" button in a Flutter-supported IDE, or press "r" if you used
        // the command line to start the app).
        //
        // Notice that the counter didn't reset back to zero; the application
        // state is not lost during the reload. To reset the state, use hot
        // restart instead.
        //
        // This works for code too, not just values: Most code changes can be
        // tested with just a hot reload.
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const MyHomePage(title: 'GPS Changer'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  static const MethodChannel _channel = MethodChannel('gpschanger/mock');
  final TextEditingController _latController = TextEditingController();
  final TextEditingController _lngController = TextEditingController();
  final TextEditingController _intervalController = TextEditingController(text: '1000');
  bool _isMocking = false;

  // Add map-related state
  GoogleMapController? _mapController;
  LatLng? _initialLocation; // Will be set from real location
  LatLng _selectedLatLng = const LatLng(0, 0); // Will be updated with real location

  // History and favorites
  int _nextHistoryId = 1;
  final List<_HistoryItem> _history = <_HistoryItem>[];
  int? _activeHistoryId; // which history marker is selected for actions
  bool _hasInitializedLocation = false; // Track if we've initialized to current location
  LatLng? _lastMockedLocation; // Track last location that was mocked

  @override
  void initState() {
    super.initState();
    _latController.addListener(_updateMarkerPosFromFields);
    _lngController.addListener(_updateMarkerPosFromFields);
    // Initialize location after permission is granted
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initToDeviceLocation();
    });
  }

  Future<bool> _ensureLocationPermission() async {
    final status = await Permission.locationWhenInUse.status;
    if (status.isGranted) return true;
    final result = await Permission.locationWhenInUse.request();
    if (result.isGranted) return true;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Location permission is required for maps and mocking.')),
      );
    }
    return false;
  }

  Future<void> _initToDeviceLocation() async {
    try {
      // Ensure services are enabled
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        await Geolocator.openLocationSettings();
        serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Please enable location services.')),
            );
          }
          return;
        }
      }

      final hasPerm = await _ensureLocationPermission();
      if (!hasPerm) return;

      final Position pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 10),
      );
      
      if (!mounted) return;
      
      final LatLng here = LatLng(pos.latitude, pos.longitude);
      
      // Temporarily remove listeners to prevent loops
      _latController.removeListener(_updateMarkerPosFromFields);
      _lngController.removeListener(_updateMarkerPosFromFields);
      
      setState(() {
        _initialLocation = here;
        _selectedLatLng = here;
        _latController.text = pos.latitude.toStringAsFixed(7);
        _lngController.text = pos.longitude.toStringAsFixed(7);
        _hasInitializedLocation = true;
      });
      
      // Re-add listeners after setting values
      _latController.addListener(_updateMarkerPosFromFields);
      _lngController.addListener(_updateMarkerPosFromFields);
      
      // Wait for map controller to be ready and center on real location
      if (_mapController != null) {
        _mapController!.animateCamera(
          CameraUpdate.newLatLngZoom(here, 16),
        );
      }
    } catch (e) {
      // Show error if it fails
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not get current location: ${e.toString()}')),
        );
      }
    }
  }

  void _updateMarkerPosFromFields() {
    // Only update if manually changed (not during programmatic updates)
    if (_hasInitializedLocation) {
      final lat = double.tryParse(_latController.text.trim());
      final lng = double.tryParse(_lngController.text.trim());
      if (lat != null && lng != null) {
        // Only update if it's actually different to avoid unnecessary rebuilds
        final newLatLng = LatLng(lat, lng);
        final latDiff = (newLatLng.latitude - _selectedLatLng.latitude).abs();
        final lngDiff = (newLatLng.longitude - _selectedLatLng.longitude).abs();
        if (latDiff > 0.000001 || lngDiff > 0.000001) {
          setState(() {
            _selectedLatLng = newLatLng;
          });
        }
      }
    }
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
    // If we already have initialized location, center the map on it
    if (_hasInitializedLocation && _initialLocation != null) {
      // Map is ready and we have real location, center it
      controller.animateCamera(
        CameraUpdate.newLatLngZoom(_initialLocation!, 16),
      );
    } else if (!_hasInitializedLocation) {
      // Try to get current location now that map is ready
      _initToDeviceLocation();
    } else if (_initialLocation == null) {
      // Fallback: try to get location if we don't have it yet
      _initToDeviceLocation();
    }
  }

  void _onMapTap(LatLng pos) {
    setState(() {
      _selectedLatLng = pos;
      _latController.text = pos.latitude.toStringAsFixed(7);
      _lngController.text = pos.longitude.toStringAsFixed(7);
      _activeHistoryId = null;
    });
  }

  void _onMarkerDragEnd(LatLng pos) {
    setState(() {
      _selectedLatLng = pos;
      _latController.text = pos.latitude.toStringAsFixed(7);
      _lngController.text = pos.longitude.toStringAsFixed(7);
    });
  }

  void _onHistoryMarkerTapped(int id) {
    setState(() {
      _activeHistoryId = id;
    });
  }

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    _intervalController.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _startMock() async {
    if (!Platform.isAndroid) {
      setState(() {});
      return;
    }
    final hasPerm = await _ensureLocationPermission();
    if (!hasPerm) return;
    final double? lat = double.tryParse(_latController.text.trim());
    final double? lng = double.tryParse(_lngController.text.trim());
    final int? intervalMs = int.tryParse(_intervalController.text.trim());
    if (lat == null || lng == null) {
      setState(() {});
      return;
    }
    
    // Always stop existing mock first to ensure clean state
    if (_isMocking) {
      try {
        await _channel.invokeMethod('stopMock');
      } catch (_) {
        // Ignore stop errors
      }
      // Wait longer for complete cleanup - critical to prevent flipping
      await Future.delayed(const Duration(milliseconds: 1500));
    }
    
    // Update state immediately to prevent multiple starts
    setState(() {
      _isMocking = true;
      _lastMockedLocation = LatLng(lat, lng);
    });
    
    try {
      await _channel.invokeMethod('startMock', {
        'lat': lat,
        'lng': lng,
        'accuracy': 5.0,
        'intervalMs': intervalMs ?? 1000,
      });
      // Only add to history after successful start
      _addToHistory(LatLng(lat, lng));
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Mock failed: ${e.message ?? 'Unknown error'}')),
        );
      }
      setState(() {
        _isMocking = false;
        // Don't update _lastMockedLocation on failure
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Mock failed: ${e.toString()}')),
        );
      }
      setState(() {
        _isMocking = false;
      });
    }
  }

  Future<void> _stopMock() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod('stopMock');
      // Wait a bit for service to fully clean up all locations
      await Future.delayed(const Duration(milliseconds: 500));
      setState(() {
        _isMocking = false;
        // Keep last mocked location to show marker - this is now the "last" location
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Stop mock failed: ${e.toString()}')),
        );
      }
      setState(() {
        _isMocking = false;
      });
    }
  }

  void _addToHistory(LatLng point) {
    final item = _HistoryItem(
      id: _nextHistoryId++,
      position: point,
      name: 'Location ${_nextHistoryId - 1}',
      isFavorite: false,
    );
    _history.add(item);
  }

  void _toggleFavoriteActive() {
    if (_activeHistoryId == null) return;
    final idx = _history.indexWhere((e) => e.id == _activeHistoryId);
    if (idx == -1) return;
    setState(() {
      _history[idx] = _history[idx].copyWith(isFavorite: !_history[idx].isFavorite);
    });
  }

  void _deleteActive() {
    if (_activeHistoryId == null) return;
    setState(() {
      _history.removeWhere((e) => e.id == _activeHistoryId);
      _activeHistoryId = null;
    });
  }

  void _navigateToMarkersList() async {
    final result = await Navigator.push<LatLng>(
      context,
      MaterialPageRoute(
        builder: (context) => MarkersListScreen(
          historyItems: _history,
          onToggleFavorite: (int id) {
            setState(() {
              final idx = _history.indexWhere((e) => e.id == id);
              if (idx != -1) {
                _history[idx] = _history[idx].copyWith(isFavorite: !_history[idx].isFavorite);
              }
            });
          },
          onDelete: (int id) {
            setState(() {
              _history.removeWhere((e) => e.id == id);
              if (_activeHistoryId == id) {
                _activeHistoryId = null;
              }
            });
          },
        ),
      ),
    );
    
    // If a marker was selected, center map on it
    if (result != null && mounted) {
      setState(() {
        _selectedLatLng = result;
        _latController.text = result.latitude.toStringAsFixed(7);
        _lngController.text = result.longitude.toStringAsFixed(7);
      });
      _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(result, 16),
      );
    }
  }

  void _clearHistory() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Clear History'),
          content: const Text('Are you sure you want to clear all location history?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                setState(() {
                  _history.clear();
                  _activeHistoryId = null;
                });
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('History cleared')),
                );
              },
              child: const Text('Clear'),
            ),
          ],
        );
      },
    );
  }

  void _showAboutDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('About Fake GPS'),
          content: const Text(
            'Fake GPS Changer\n\n'
            'Version 1.0.0\n\n'
            'Change your device location for testing and development purposes.\n\n'
            'Note: Make sure this app is set as the Mock Location app in Developer Options.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Fake GPS'),
        leading: Builder(
          builder: (BuildContext context) {
            return IconButton(
              icon: const Icon(Icons.menu),
              onPressed: () {
                Scaffold.of(context).openDrawer();
              },
            );
          },
        ),
        actions: [
          IconButton(
            tooltip: _isMocking ? 'Stop' : 'Start',
            icon: Icon(_isMocking ? Icons.stop : Icons.play_arrow),
            onPressed: _isMocking ? _stopMock : _startMock,
          ),
          IconButton(
            icon: const Icon(Icons.tune),
            onPressed: () {},
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (String value) {
              switch (value) {
                case 'settings':
                  // TODO: Open settings screen
                  break;
                case 'clear_history':
                  _clearHistory();
                  break;
                case 'show_favorites':
                  // TODO: Show favorites only
                  break;
                case 'about':
                  _showAboutDialog();
                  break;
              }
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                value: 'settings',
                child: Row(
                  children: [
                    Icon(Icons.settings, size: 20),
                    SizedBox(width: 12),
                    Text('Settings'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'show_favorites',
                child: Row(
                  children: [
                    Icon(Icons.favorite, size: 20, color: Colors.red),
                    SizedBox(width: 12),
                    Text('Show Favorites'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'clear_history',
                child: Row(
                  children: [
                    Icon(Icons.delete_sweep, size: 20),
                    SizedBox(width: 12),
                    Text('Clear History'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: 'about',
                child: Row(
                  children: [
                    Icon(Icons.info, size: 20),
                    SizedBox(width: 12),
                    Text('About'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: <Widget>[
            DrawerHeader(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.gps_fixed,
                    color: Colors.white,
                    size: 40,
                  ),
                  SizedBox(width: 16),
            Text(
                    'Fake GPS',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.map),
              title: const Text('Map'),
              onTap: () {
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.location_on),
              title: const Text('Markers'),
              onTap: () {
                Navigator.pop(context);
                _navigateToMarkersList();
              },
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          // Map stays full-screen behind overlays
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: _initialLocation ?? _selectedLatLng,
                zoom: _initialLocation != null ? 16 : 5,
              ),
              markers: _buildMarkers(),
              onMapCreated: _onMapCreated,
              onTap: _onMapTap,
              myLocationEnabled: !_isMocking, // Show real location when not mocking
              myLocationButtonEnabled: !_isMocking,
            ),
          ),
          // Top action bubble for selected history marker
          if (_activeHistoryId != null)
            Positioned(
              top: 90,
              left: 24,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.95),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 10, offset: const Offset(0, 2)),
                  ],
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: _deleteActive,
                      icon: const Icon(Icons.delete_outline),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Favorite',
                      onPressed: _toggleFavoriteActive,
                      icon: Icon(
                        _history.firstWhere((e) => e.id == _activeHistoryId!).isFavorite
                            ? Icons.favorite
                            : Icons.favorite_border,
                        color: Colors.red,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          // Bottom coordinate display
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Container
              (
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.95),
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 8, offset: const Offset(0, 2)),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Latitude:\n${_selectedLatLng.latitude.toStringAsFixed(5)}'),
                  Text('Longitude:\n${_selectedLatLng.longitude.toStringAsFixed(5)}'),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _isMocking ? _stopMock : _startMock,
        child: Icon(_isMocking ? Icons.stop : Icons.play_arrow),
      ),
    );
  }

  Set<Marker> _buildMarkers() {
    final Set<Marker> markers = <Marker>{};
    
    if (_isMocking) {
      // When actively mocking, ONLY show the active mocking marker
      if (_lastMockedLocation != null) {
        markers.add(
          Marker(
            markerId: const MarkerId('active_mock'),
            position: _lastMockedLocation!,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
            infoWindow: const InfoWindow(title: 'Mocking Active'),
          ),
        );
      }
      // Don't show other markers when mocking to avoid confusion
    } else {
      // When NOT mocking, show selection and last mocked location
      // Current selection marker (draggable)
      markers.add(
        Marker(
          markerId: const MarkerId('mock_location'),
          position: _selectedLatLng,
          draggable: true,
          onDragEnd: _onMarkerDragEnd,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
          infoWindow: const InfoWindow(title: 'Selected Location'),
        ),
      );
      
      // Last mocked location marker
      if (_lastMockedLocation != null) {
        markers.add(
          Marker(
            markerId: const MarkerId('last_mocked'),
            position: _lastMockedLocation!,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
            infoWindow: const InfoWindow(title: 'Last Mocked Location'),
          ),
        );
      }
      
      // History markers (but exclude the last mocked location to avoid duplicate)
      for (final item in _history) {
        // Skip if this is the same as last mocked location
        if (_lastMockedLocation != null &&
            (item.position.latitude - _lastMockedLocation!.latitude).abs() < 0.0001 &&
            (item.position.longitude - _lastMockedLocation!.longitude).abs() < 0.0001) {
          continue;
        }
        markers.add(
          Marker(
            markerId: MarkerId('hist_${item.id}'),
            position: item.position,
            icon: BitmapDescriptor.defaultMarkerWithHue(
              item.isFavorite ? BitmapDescriptor.hueRed : BitmapDescriptor.hueBlue,
            ),
            onTap: () => _onHistoryMarkerTapped(item.id),
            infoWindow: InfoWindow(title: item.name),
          ),
        );
      }
    }
    return markers;
  }
}

class _HistoryItem {
  final int id;
  final LatLng position;
  final String name;
  final bool isFavorite;

  const _HistoryItem({required this.id, required this.position, required this.name, required this.isFavorite});

  _HistoryItem copyWith({int? id, LatLng? position, String? name, bool? isFavorite}) {
    return _HistoryItem(
      id: id ?? this.id,
      position: position ?? this.position,
      name: name ?? this.name,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }
}

class MarkersListScreen extends StatelessWidget {
  final List<_HistoryItem> historyItems;
  final Function(int) onToggleFavorite;
  final Function(int) onDelete;

  const MarkersListScreen({
    super.key,
    required this.historyItems,
    required this.onToggleFavorite,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Markers'),
      ),
      body: historyItems.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.location_off,
                    size: 64,
                    color: Colors.grey[400],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No markers yet',
                    style: TextStyle(
                      fontSize: 18,
                      color: Colors.grey[600],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Start mocking locations to see them here',
                    style: TextStyle(
                      fontSize: 14,
                      color: Colors.grey[500],
                    ),
                  ),
                ],
              ),
            )
          : ListView.builder(
              itemCount: historyItems.length,
              itemBuilder: (context, index) {
                final item = historyItems[index];
                return ListTile(
                  leading: Icon(
                    item.isFavorite ? Icons.favorite : Icons.location_on,
                    color: item.isFavorite ? Colors.red : Colors.blue,
                  ),
                  title: Text(item.name),
                  subtitle: Text(
                    '${item.position.latitude.toStringAsFixed(5)}, ${item.position.longitude.toStringAsFixed(5)}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(
                          item.isFavorite ? Icons.favorite : Icons.favorite_border,
                          color: Colors.red,
                        ),
                        onPressed: () => onToggleFavorite(item.id),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (context) => AlertDialog(
                              title: const Text('Delete Marker'),
                              content: Text('Delete ${item.name}?'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Cancel'),
                                ),
                                TextButton(
                                  onPressed: () {
                                    onDelete(item.id);
                                    Navigator.pop(context);
                                  },
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  onTap: () {
                    Navigator.pop(context, item.position);
                  },
                );
              },
            ),
    );
  }
}
