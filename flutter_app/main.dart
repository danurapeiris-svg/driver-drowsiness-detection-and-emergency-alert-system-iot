import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

void main() {
  runApp(const DrowsinessApp());
}

class DrowsinessApp extends StatelessWidget {
  const DrowsinessApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Driver Drowsiness Detection',
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: const DashboardPage(),
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  // =========================================================
  // ESP32 SETTINGS
  // =========================================================

  final String esp32Ip = '';

  String currentState = 'NORMAL';
  bool esp32Online = false;
  bool sending = false;

  // =========================================================
  // EMERGENCY INFORMATION
  // =========================================================
  DateTime? emergencyTime;
  String emergencyMessage = '';
  bool emergencyActive = false;

  bool gpsValid = false;
  double? latitude;
  double? longitude;
  Timer? gpsTimer;

  Timer? statusTimer;

  // =========================================================
  // STATE INFORMATION
  // =========================================================

  Color get stateColor {
    switch (currentState) {
      case 'MILD':
        return Colors.amber;
      case 'SEVERE1':
        return Colors.orange;
      case 'SEVERE2':
        return Colors.red;
      default:
        return Colors.green;
    }
  }

  String get stateDescription {
    switch (currentState) {
      case 'MILD':
        return 'Mild drowsiness detected';
      case 'SEVERE1':
        return 'Severe drowsiness detected';
      case 'SEVERE2':
        return 'CRITICAL DROWSINESS';
      default:
        return 'Driver is alert';
    }
  }

  IconData get stateIcon {
    switch (currentState) {
      case 'MILD':
        return Icons.warning_amber_rounded;
      case 'SEVERE1':
        return Icons.warning_rounded;
      case 'SEVERE2':
        return Icons.dangerous_rounded;
      default:
        return Icons.check_circle_rounded;
    }
  }

  // =========================================================
  // SEND STATE TO ESP32
  // =========================================================

  Future<void> sendState(String state) async {
    setState(() {
      sending = true;
    });

    try {
      final url = Uri.parse('http://$esp32Ip/state?value=$state');

      final response = await http.get(url);

      if (response.statusCode == 200) {
        setState(() {
          currentState = state;
          esp32Online = true;

          if (state == 'SEVERE2') {
            emergencyActive = true;
            emergencyTime = DateTime.now();
            emergencyMessage = 'Critical drowsiness detected. Vehicle emergency state activated.';
          } else {
            emergencyActive = false;
            emergencyMessage = '';
          }
        });
      } else {
        setState(() {
          esp32Online = false;
        });
      }
    } catch (e) {
      setState(() {
        esp32Online = false;
      });
    }

    setState(() {
      sending = false;
    });
  }

  // =========================================================
  // CHECK ESP32 STATUS
  // =========================================================

  Future<void> checkStatus() async {
    try {
      final url = Uri.parse('http://$esp32Ip/state');

      final response = await http.get(url);

      if (response.statusCode == 200) {
        final body = response.body.trim();

        String detectedState = 'NORMAL';

        if (body.contains('STATE:SEVERE2')) {
          detectedState = 'SEVERE2';
        } else if (body.contains('STATE:SEVERE1')) {
          detectedState = 'SEVERE1';
        } else if (body.contains('STATE:MILD')) {
          detectedState = 'MILD';
        } else if (body.contains('STATE:NORMAL')) {
          detectedState = 'NORMAL';
        }

        setState(() {
          esp32Online = true;
          currentState = detectedState;

          if (detectedState == 'SEVERE2') {
            if (!emergencyActive) {
              emergencyTime = DateTime.now();
              emergencyActive = true;

              emergencyMessage = 'Critical drowsiness detected. Vehicle emergency state activated.';

              Future.delayed(const Duration(milliseconds: 200), () {
                showEmergencyPopup();
              });
            }
          } else {
            emergencyActive = false;
            emergencyMessage = '';
          }
        });
      } else {
        setState(() {
          esp32Online = false;
        });
      }
    } catch (e) {
      setState(() {
        esp32Online = false;
      });
    }
  }

  // =========================================================
  // CHECK ESP32 GPS
  // =========================================================

  Future<void> checkGPS() async {
    try {
      final url = Uri.parse('http://$esp32Ip/gps');

      final response = await http.get(url);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        if (data['valid'] == true) {
          setState(() {
            gpsValid = true;
            latitude = (data['latitude'] as num).toDouble();
            longitude = (data['longitude'] as num).toDouble();
          });
        } else {
          setState(() {
            gpsValid = false;
          });
        }
      }
    } catch (e) {
      setState(() {
        gpsValid = false;
      });
    }
  }

  // =========================================================
  // START
  // =========================================================

  @override
  void initState() {
    super.initState();

    checkStatus();
    checkGPS();

    statusTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      checkStatus();
      checkGPS();
    });
  }

  // =========================================================
  // OPEN GPS LOCATION IN GOOGLE MAPS
  // =========================================================
  Future<void> openGoogleMaps() async {
    if (!gpsValid || latitude == null || longitude == null) {
      return;
    }

    final Uri url = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude',
    );

    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      // Fallback: open using the normal platform handler
      await launchUrl(url, mode: LaunchMode.platformDefault);
    }
  }

  // =========================================================
  // SHOW EMERGENCY POPUP
  // =========================================================

  void showEmergencyPopup() {
    if (!mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_rounded, color: Colors.red, size: 32),
              SizedBox(width: 10),
              Text(
                'EMERGENCY ALERT',
                style: TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          content: const Text(
            'Critical drowsiness detected!\n\n'
            'Vehicle emergency state activated.',
            style: TextStyle(fontSize: 16),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },
              child: const Text('DISMISS'),
            ),
            ElevatedButton.icon(
              onPressed: gpsValid
                  ? () async {
                      Navigator.pop(context);
                      await openGoogleMaps();
                    }
                  : null,
              icon: const Icon(Icons.location_on),
              label: const Text('VIEW LOCATION'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        );
      },
    );
  }

  // =========================================================
  // STOP TIMER
  // =========================================================

  @override
  void dispose() {
    statusTimer?.cancel();
    gpsTimer?.cancel();
    super.dispose();
  }

  // =========================================================
  // BUTTON
  // =========================================================

  Widget stateButton(String state, String label, IconData icon, Color color) {
    final bool selected = currentState == state;

    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: ElevatedButton(
          onPressed: sending
              ? null
              : () {
                  sendState(state);
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: selected ? color : Colors.grey.shade800,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
          ),
          child: Column(
            children: [
              Icon(icon, size: 30),
              const SizedBox(height: 8),
              Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================
  // BUILD DASHBOARD
  // =========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Driver Drowsiness Detection',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
      ),

      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),

        child: Column(
          children: [
            // =================================================
            // SYSTEM STATUS
            // =================================================

            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),

                child: Row(
                  children: [
                    Icon(
                      esp32Online ? Icons.wifi : Icons.wifi_off,
                      color: esp32Online ? Colors.green : Colors.red,
                      size: 35,
                    ),

                    const SizedBox(width: 15),

                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,

                      children: [
                        const Text(
                          'ESP32 DevKit',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),

                        const SizedBox(height: 5),

                        Text(
                          esp32Online ? 'SYSTEM ONLINE' : 'SYSTEM OFFLINE',

                          style: TextStyle(
                            color: esp32Online ? Colors.green : Colors.red,

                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 25),

            // =================================================
            // CURRENT STATE
            // =================================================
            Card(
              color: stateColor.withValues(alpha: 0.15),

              child: Padding(
                padding: const EdgeInsets.all(30),

                child: Column(
                  children: [
                    Icon(stateIcon, color: stateColor, size: 75),

                    const SizedBox(height: 15),

                    const Text(
                      'CURRENT DRIVER STATE',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 10),

                    Text(
                      currentState,
                      style: TextStyle(
                        color: stateColor,
                        fontSize: 42,
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 5),

                    Text(
                      stateDescription,
                      style: TextStyle(color: stateColor, fontSize: 17),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 25),

            // =================================================
            // GPS LOCATION
            // =================================================
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.location_on,
                          color: gpsValid ? Colors.green : Colors.red,
                          size: 32,
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'GPS LOCATION',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    if (gpsValid) ...[
                      const Text(
                        'GPS FIX AVAILABLE',
                        style: TextStyle(
                          color: Colors.green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Latitude: ${latitude!.toStringAsFixed(6)}',
                        style: const TextStyle(fontSize: 16),
                      ),
                      Text(
                        'Longitude: ${longitude!.toStringAsFixed(6)}',
                        style: const TextStyle(fontSize: 16),
                      ),
                      const SizedBox(height: 15),
                      ElevatedButton.icon(
                        onPressed: openGoogleMaps,
                        icon: const Icon(Icons.map),
                        label: const Text('View Location on Google Maps'),
                      ),
                    ] else ...[
                      const Text(
                        'Waiting for GPS signal...',
                        style: TextStyle(color: Colors.red, fontSize: 16),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const SizedBox(height: 25),

            // =================================================
            // EMERGENCY ALERT
            // =================================================
            if (emergencyActive)
              Card(
                color: Colors.red.withValues(alpha: 0.15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                  side: const BorderSide(color: Colors.red, width: 2),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.dangerous_rounded,
                            color: Colors.red,
                            size: 32,
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'EMERGENCY ALERT',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: Colors.red,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (emergencyTime != null)
                        Row(
                          children: [
                            const Icon(Icons.access_time, size: 18),
                            const SizedBox(width: 8),
                            Text(
                              'Alert time: '
                              '${emergencyTime!.hour.toString().padLeft(2, '0')}:'
                              '${emergencyTime!.minute.toString().padLeft(2, '0')}:'
                              '${emergencyTime!.second.toString().padLeft(2, '0')}',
                              style: const TextStyle(fontSize: 15),
                            ),
                          ],
                        ),
                      const SizedBox(height: 15),
                      Text(
                        emergencyMessage,
                        style: const TextStyle(fontSize: 15),
                      ),
                      const SizedBox(height: 15),
                      Row(
                        children: [
                          const Icon(Icons.car_crash, color: Colors.red),
                          const SizedBox(width: 8),
                          const Text(
                            'Vehicle: STOPPED',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.red,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: gpsValid ? openGoogleMaps : null,
                          icon: const Icon(Icons.location_on),
                          label: const Text(
                            'VIEW LOCATION',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            const SizedBox(height: 25),

            // =================================================
            // MANUAL TEST
            // =================================================
            const Align(
              alignment: Alignment.centerLeft,

              child: Text(
                'Manual State Test',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
            ),

            const SizedBox(height: 12),

            Row(
              children: [
                stateButton(
                  'NORMAL',
                  'NORMAL',
                  Icons.check_circle,
                  Colors.green,
                ),

                stateButton('MILD', 'MILD', Icons.warning_amber, Colors.amber),
              ],
            ),

            Row(
              children: [
                stateButton(
                  'SEVERE1',
                  'SEVERE 1',
                  Icons.warning,
                  Colors.orange,
                ),

                stateButton('SEVERE2', 'SEVERE 2', Icons.dangerous, Colors.red),
              ],
            ),

            const SizedBox(height: 30),

            // =================================================
            // REFRESH
            // =================================================
            ElevatedButton.icon(
              onPressed: checkStatus,

              icon: const Icon(Icons.refresh),

              label: const Text('Refresh ESP32 Status'),

              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 25,
                  vertical: 15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
