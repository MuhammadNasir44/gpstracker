import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
  final TextEditingController _latController = TextEditingController(text: '37.4219999');
  final TextEditingController _lngController = TextEditingController(text: '-122.0840575');
  final TextEditingController _intervalController = TextEditingController(text: '1000');
  String _status = 'Idle';
  bool _isMocking = false;

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    _intervalController.dispose();
    super.dispose();
  }

  Future<void> _startMock() async {
    if (!Platform.isAndroid) {
      setState(() {
        _status = 'Unsupported on this platform (Android only)';
      });
      return;
    }
    final double? lat = double.tryParse(_latController.text.trim());
    final double? lng = double.tryParse(_lngController.text.trim());
    final int? intervalMs = int.tryParse(_intervalController.text.trim());
    if (lat == null || lng == null) {
      setState(() {
        _status = 'Enter valid latitude and longitude';
      });
      return;
    }
    try {
      await _channel.invokeMethod('startMock', {
        'lat': lat,
        'lng': lng,
        'accuracy': 5.0,
        'intervalMs': intervalMs ?? 1000,
      });
      setState(() {
        _isMocking = true;
        _status = 'Mocking at ($lat, $lng)';
      });
    } on PlatformException catch (e) {
      setState(() {
        _status = e.message ?? 'Failed to start mock';
      });
    }
  }

  Future<void> _stopMock() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod('stopMock');
      setState(() {
        _isMocking = false;
        _status = 'Stopped';
      });
    } catch (_) {
      setState(() {
        _isMocking = false;
        _status = 'Stopped';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // This method is rerun every time setState is called, for instance as done
    // by the _incrementCounter method above.
    //
    // The Flutter framework has been optimized to make rerunning build methods
    // fast, so that you can just rebuild anything that needs updating rather
    // than having to individually change instances of widgets.
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(widget.title),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: _latController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'Latitude'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _lngController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'Longitude'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _intervalController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Interval (ms)'),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ElevatedButton(
                    onPressed: _isMocking ? null : _startMock,
                    child: const Text('Start Mock'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: _isMocking ? _stopMock : null,
                    child: const Text('Stop'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                _status,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              if (Platform.isAndroid)
                const Text(
                  'Tip: In Developer Options, set this app as the Mock Location app. Then start mocking and open Google Maps.',
                  textAlign: TextAlign.center,
                )
              else
                const Text(
                  'iOS does not allow apps to spoof location. Use Xcode GPX for simulator/dev only.',
                  textAlign: TextAlign.center,
                ),
            ],
          ),
        ),
      ),
      // No FAB needed
    );
  }
}
