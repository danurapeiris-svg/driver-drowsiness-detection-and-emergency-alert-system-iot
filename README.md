# Driver Drowsiness Detection and Emergency Alert System

An IoT system that detects signs of driver drowsiness and sends an emergency alert.

## Features
- Drowsiness detection from a camera using Python (OpenCV, dlib)
- GPS location tracking
- Flutter dashboard

## Hardware and Software
- ESP32 DevKit, ESP32-CAM, GPS module
- Python, OpenCV, dlib, Flutter

## How It Works
There are four states in the system:
1. Normal State: No drowsiness is detected.
2. Mild State: If drowsiness is detected continuously for 1.5 seconds, the system activates a beep alert.
3. Severe 1 State: If the same condition continues for 3 seconds, the system activates a beep alert and reduces the vehicle's speed by 50%.
4. Severe 2 State: If drowsiness continues for 5 seconds or longer, the system reduces the vehicle's speed by 100%, activates the hazard lights, and shares the driver's live GPS location with their relatives or emergency contacts.

Technical part:
Drowsiness detection is handled using Python. The ESP32-CAM continuously captures images, which are processed by Python to calculate the distance between the driver's eyes and determine whether drowsiness is present.

Mobile Application:
One of the driver's relatives can use the mobile application. When the system reaches the Severe 2 state, the relative receives an emergency notification containing the driver's live location.

## How to Run
[Setup steps for esp32, python and flutter_app]

## Team
- Danura: [Coding and system development]
