import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  runApp(const RobotArmApp());
}

class RobotArmApp extends StatelessWidget {
  const RobotArmApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '6-DOF Robot Arm Controller',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.cyan,
          brightness: Brightness.dark,
        ),
        sliderTheme: const SliderThemeData(
          trackHeight: 8,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 13),
        ),
      ),
      home: const ConnectScreen(),
    );
  }
}

// ============================================================
// SERVO MODEL
// ============================================================
class ServoConfig {
  final int id; // 1..6 (matches s1..s6 in ESP32)
  final String name;
  double angle;

  ServoConfig({required this.id, required this.name, this.angle = 90});
}

// ============================================================
// SCREEN 1: BLUETOOTH CONNECT
// ============================================================
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  List<BluetoothDevice> _devices = [];
  bool _isConnecting = false;
  String _status = "Select your ESP32 (ROBOT_ARM_BASE)";

  @override
  void initState() {
    super.initState();
    _initBluetooth();
  }

  Future<void> _initBluetooth() async {
    await [
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.location,
    ].request();

    final bonded = await FlutterBluetoothSerial.instance.getBondedDevices();
    setState(() {
      _devices = bonded;
    });
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
    setState(() {
      _isConnecting = true;
      _status = "Connecting to ${device.name}...";
    });

    try {
      final connection = await BluetoothConnection.toAddress(device.address);
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => InitialPoseScreen(connection: connection),
        ),
      );
    } catch (e) {
      setState(() {
        _isConnecting = false;
        _status = "Connection failed. Make sure ESP32 is ON and paired.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Connect Robot Arm')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_status, style: const TextStyle(fontSize: 16)),
          ),
          if (_isConnecting) const LinearProgressIndicator(),
          Expanded(
            child: ListView.builder(
              itemCount: _devices.length,
              itemBuilder: (context, index) {
                final d = _devices[index];
                return ListTile(
                  leading: const Icon(Icons.bluetooth, color: Colors.cyan),
                  title: Text(d.name ?? 'Unknown Device'),
                  subtitle: Text(d.address),
                  trailing: ElevatedButton(
                    onPressed: _isConnecting ? null : () => _connectToDevice(d),
                    child: const Text('CONNECT'),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: OutlinedButton.icon(
              onPressed: _initBluetooth,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh Paired Devices'),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// SCREEN 2: INITIAL POSITION SETUP (SET & SAVE HOME)
// ============================================================
class InitialPoseScreen extends StatefulWidget {
  final BluetoothConnection connection;
  const InitialPoseScreen({super.key, required this.connection});

  @override
  State<InitialPoseScreen> createState() => _InitialPoseScreenState();
}

class _InitialPoseScreenState extends State<InitialPoseScreen> {
  final List<ServoConfig> _servos = [
    ServoConfig(id: 1, name: 'BASE (360°)', angle: 90),
    ServoConfig(id: 2, name: 'SHOULDER', angle: 90),
    ServoConfig(id: 3, name: 'ELBOW', angle: 90),
    ServoConfig(id: 4, name: 'WRIST', angle: 90),
    ServoConfig(id: 5, name: 'WRIST ROT', angle: 90),
    ServoConfig(id: 6, name: 'GRIPPER', angle: 90),
  ];

  bool _hasSavedPose = false;

  @override
  void initState() {
    super.initState();
    _loadSavedAngles();
  }

  Future<void> _loadSavedAngles() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('initial_pose');
    if (saved != null && saved.length == 6) {
      setState(() {
        for (int i = 0; i < 6; i++) {
          _servos[i].angle = double.tryParse(saved[i]) ?? 90;
        }
        _hasSavedPose = true;
      });
    }
  }

  void _sendServo(int id, double angle) {
    final cmd = 's$id${angle.round()}\n';
    widget.connection.output.add(Uint8List.fromList(utf8.encode(cmd)));
  }

  Future<void> _saveAndContinue({bool applyToArm = true}) async {
    final prefs = await SharedPreferences.getInstance();
    final list = _servos.map((s) => s.angle.round().toString()).toList();
    await prefs.setStringList('initial_pose', list);

    if (applyToArm) {
      for (final s in _servos) {
        _sendServo(s.id, s.angle);
        await Future.delayed(const Duration(milliseconds: 120));
      }
    }

    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => MainControllerScreen(
          connection: widget.connection,
          initialPose: _servos.map((s) => s.angle).toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Step 1: Set Initial Position')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: Colors.cyan.withOpacity(0.15),
            child: const Text(
              'Move the sliders to set your arm\'s startup position. Tap SAVE & CONTINUE to lock it as Home.',
              textAlign: TextAlign.center,
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _servos.length,
              itemBuilder: (context, i) {
                final s = _servos[i];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'S${s.id} - ${s.name}',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            Text(
                              '${s.angle.round()}°',
                              style: const TextStyle(
                                color: Colors.cyanAccent,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: s.angle,
                          min: 0,
                          max: 180,
                          divisions: 180,
                          onChanged: (val) {
                            setState(() => s.angle = val);
                            _sendServo(s.id, val);
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                if (_hasSavedPose)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _saveAndContinue(applyToArm: true),
                      child: const Text('LOAD SAVED & GO'),
                    ),
                  ),
                if (_hasSavedPose) const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _saveAndContinue(applyToArm: false),
                    icon: const Icon(Icons.save),
                    label: const Text('SAVE & CONTINUE'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// SCREEN 3: MAIN MIT-STYLE CONTROLLER + DIAGRAM + SAVE / SET
// ============================================================
class MainControllerScreen extends StatefulWidget {
  final BluetoothConnection connection;
  final List<double> initialPose;

  const MainControllerScreen({
    super.key,
    required this.connection,
    required this.initialPose,
  });

  @override
  State<MainControllerScreen> createState() => _MainControllerScreenState();
}

class _MainControllerScreenState extends State<MainControllerScreen> {
  late List<ServoConfig> _servos;
  final List<List<double>> _savedSteps = [];
  bool _isPlaying = false;

  @override
  void initState() {
    super.initState();
    _servos = [
      ServoConfig(id: 1, name: 'BASE', angle: widget.initialPose[0]),
      ServoConfig(id: 2, name: 'SHOULDER', angle: widget.initialPose[1]),
      ServoConfig(id: 3, name: 'ELBOW', angle: widget.initialPose[2]),
      ServoConfig(id: 4, name: 'WRIST', angle: widget.initialPose[3]),
      ServoConfig(id: 5, name: 'ROTATE', angle: widget.initialPose[4]),
      ServoConfig(id: 6, name: 'GRIPPER', angle: widget.initialPose[5]),
    ];
  }

  void _sendServo(int id, double angle) {
    final cmd = 's$id${angle.round()}\n';
    widget.connection.output.add(Uint8List.fromList(utf8.encode(cmd)));
  }

  void _saveCurrentStep() {
    setState(() {
      _savedSteps.add(_servos.map((s) => s.angle).toList());
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved Pose #${_savedSteps.length}')),
    );
  }

  Future<void> _goHome() async {
    for (int i = 0; i < 6; i++) {
      setState(() => _servos[i].angle = widget.initialPose[i]);
      _sendServo(_servos[i].id, widget.initialPose[i]);
      await Future.delayed(const Duration(milliseconds: 120));
    }
  }

  Future<void> _playSteps() async {
    if (_savedSteps.isEmpty || _isPlaying) return;
    setState(() => _isPlaying = true);
    for (final pose in _savedSteps) {
      for (int i = 0; i < 6; i++) {
        setState(() => _servos[i].angle = pose[i]);
        _sendServo(_servos[i].id, pose[i]);
      }
      await Future.delayed(const Duration(milliseconds: 900));
    }
    setState(() => _isPlaying = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Robot Arm Controller'),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Text('Steps: ${_savedSteps.length}'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Top Sample Robot Arm Diagram with Live Pointers
          SizedBox(
            height: 150,
            width: double.infinity,
            child: CustomPaint(
              painter: ArmDiagramPainter(_servos.map((s) => s.angle).toList()),
            ),
          ),
          const Divider(height: 1),
          // Big Full-Width Sliders with +/- Fine Tune
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              itemCount: _servos.length,
              itemBuilder: (context, i) {
                final s = _servos[i];
                return Row(
                  children: [
                    SizedBox(
                      width: 78,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'S${s.id} ${s.name}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${s.angle.round()}°',
                            style: const TextStyle(color: Colors.cyanAccent, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, size: 22),
                      onPressed: () {
                        final v = (s.angle - 1).clamp(0.0, 180.0);
                        setState(() => s.angle = v);
                        _sendServo(s.id, v);
                      },
                    ),
                    Expanded(
                      child: Slider(
                        value: s.angle,
                        min: 0,
                        max: 180,
                        onChanged: (val) {
                          setState(() => s.angle = val);
                          _sendServo(s.id, val);
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline, size: 22),
                      onPressed: () {
                        final v = (s.angle + 1).clamp(0.0, 180.0);
                        setState(() => s.angle = v);
                        _sendServo(s.id, v);
                      },
                    ),
                  ],
                );
              },
            ),
          ),
          // Bottom Bar: SAVE | SET (HOME) | PLAY
          Container(
            padding: const EdgeInsets.all(10),
            color: Colors.black26,
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _saveCurrentStep,
                    icon: const Icon(Icons.save),
                    label: const Text('SAVE'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _goHome,
                    icon: const Icon(Icons.home),
                    label: const Text('SET / HOME'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isPlaying ? null : _playSteps,
                    icon: const Icon(Icons.play_arrow),
                    label: Text(_isPlaying ? 'PLAYING' : 'PLAY'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// SAMPLE ROBOT ARM DIAGRAM PAINTER
// ============================================================
class ArmDiagramPainter extends CustomPainter {
  final List<double> angles;
  ArmDiagramPainter(this.angles);

  @override
  void paint(Canvas canvas, Size size) {
    final linkPaint = Paint()
      ..color = Colors.cyanAccent
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;

    final jointPaint = Paint()..color = Colors.orangeAccent;

    // Simple visual schematic points representing the 6 joints
    final pBase = Offset(size.width * 0.25, size.height * 0.85);
    final pShoulder = Offset(size.width * 0.25, size.height * 0.65);
    final pElbow = Offset(size.width * 0.48, size.height * 0.30);
    final pWrist = Offset(size.width * 0.72, size.height * 0.42);
    final pGrip = Offset(size.width * 0.86, size.height * 0.42);

    canvas.drawLine(pBase, pShoulder, linkPaint);
    canvas.drawLine(pShoulder, pElbow, linkPaint);
    canvas.drawLine(pElbow, pWrist, linkPaint);
    canvas.drawLine(pWrist, pGrip, linkPaint);

    final joints = [
      (pBase, 'S1 ${angles[0].round()}°'),
      (pShoulder, 'S2 ${angles[1].round()}°'),
      (pElbow, 'S3 ${angles[2].round()}°'),
      (pWrist, 'S4 ${angles[3].round()}°'),
      (pGrip, 'S6 ${angles[5].round()}°'),
    ];

    for (final j in joints) {
      canvas.drawCircle(j.$1, 7, jointPaint);
      final tp = TextPainter(
        text: TextSpan(
          text: j.$2,
          style: const TextStyle(color: Colors.white, fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, j.$1 + const Offset(-16, -24));
    }
  }

  @override
  bool shouldRepaint(covariant ArmDiagramPainter oldDelegate) => true;
}