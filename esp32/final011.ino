#include ""
#include <WiFi.h>
#include <TinyGPS++.h>
#include <WebServer.h>

// ============================================================
// PINS
// ============================================================

// Buzzer
#define BUZZER_PIN 25

// Hazard LED
#define HAZARD_LED_PIN 27

// L298N
#define ENA 32
#define IN1 18
#define IN2 19
#define IN3 21
#define IN4 22
#define ENB 33

// GPS
#define GPS_RX 16
#define GPS_TX 17


// ============================================================
// WIFI
// ============================================================

const char* ssid = WIFI_SSID;
const char* password = WIFI_PASSWORD;


// ============================================================
// WEB SERVER
// ============================================================

WebServer server(80);


// ============================================================
// GPS
// ============================================================

TinyGPSPlus gps;

HardwareSerial GPSserial(2);


// ============================================================
// STATE
// ============================================================

String currentState = "NORMAL";


// ============================================================
// HAZARD LED
// ============================================================

unsigned long lastHazardToggle = 0;

bool hazardIsOn = false;

const unsigned long HAZARD_BLINK_INTERVAL = 500;


// ============================================================
// MOTOR SPEED
// ============================================================

const int MOTOR_STOP = 0;

const int MOTOR_SLOW = 128;   // ~50%

const int MOTOR_FULL = 255;   // 100%


// ============================================================
// SETUP
// ============================================================

void setup()
{
  Serial.begin(9600);


  // ----------------------------------------------------------
  // Buzzer
  // ----------------------------------------------------------

  pinMode(BUZZER_PIN, OUTPUT);

  digitalWrite(BUZZER_PIN, LOW);


  // ----------------------------------------------------------
  // Hazard LED
  // ----------------------------------------------------------

  pinMode(HAZARD_LED_PIN, OUTPUT);

  digitalWrite(HAZARD_LED_PIN, LOW);


  // ----------------------------------------------------------
  // L298N direction pins
  // ----------------------------------------------------------

  pinMode(IN1, OUTPUT);
  pinMode(IN2, OUTPUT);

  pinMode(IN3, OUTPUT);
  pinMode(IN4, OUTPUT);


  // ----------------------------------------------------------
  // L298N PWM
  // ----------------------------------------------------------

  ledcAttach(ENA, 1000, 8);
  ledcAttach(ENB, 1000, 8);


  // Start with motors stopped

  stopMotors();


  // ----------------------------------------------------------
  // GPS
  // ----------------------------------------------------------

  GPSserial.begin(
    9600,
    SERIAL_8N1,
    GPS_RX,
    GPS_TX
  );


  // ----------------------------------------------------------
  // WiFi
  // ----------------------------------------------------------

  Serial.print("Connecting WiFi");

  WiFi.begin(
    ssid,
    password
  );


  while (WiFi.status() != WL_CONNECTED)
  {
    delay(500);

    Serial.print(".");
  }


  Serial.println();

  Serial.println("WiFi Connected");

  Serial.print("ESP32 DevKit IP: ");

  Serial.println(WiFi.localIP());


  Serial.println("System Ready");

  Serial.println("Driver Drowsiness ESP32 DevKit");

  Serial.println("System: ONLINE");

  Serial.println("Current State: NORMAL");


  // ----------------------------------------------------------
  // Web server routes
  // ----------------------------------------------------------

  server.on("/", handleRoot);
  server.on("/state", handleStateRequest);
  server.on("/gps", handleGPSRequest);
  server.begin();

  Serial.println("HTTP Server Started");
  Serial.print("Web Server: http://");
  Serial.println(WiFi.localIP());

  handleState();  // apply initial NORMAL state (motors -> 100%)
}


// ============================================================
// LOOP
// ============================================================

void loop()
{
  // ----------------------------------------------------------
  // Handle incoming HTTP requests
  // ----------------------------------------------------------

  server.handleClient();


  // ----------------------------------------------------------
  // Read GPS continuously
  // ----------------------------------------------------------

  while (GPSserial.available())
  {
    gps.encode(
      GPSserial.read()
    );
  }


  // ----------------------------------------------------------
  // Buzzer
  // ----------------------------------------------------------

  updateBuzzer();


  // ----------------------------------------------------------
  // Hazard LED
  // ----------------------------------------------------------

  updateHazardLED();
}


// ============================================================
// WEB SERVER HANDLERS
// ============================================================

void handleRoot()
{
  String message =
    "Driver Drowsiness ESP32 DevKit\n"
    "System: ONLINE\n"
    "Current State: " + currentState + "\n";

  server.send(
    200,
    "text/plain",
    message
  );
}

// Read-only status responder — handles GET /state with no "value"
// argument. Kept separate from the FSM's handleState() function
// (further down) to avoid a name collision.
void handleStateStatus()
{
  server.sendHeader("Access-Control-Allow-Origin", "*");

  server.send(
    200,
    "text/plain",
    "OK\nSTATE:" + currentState
  );
}


// Renamed from the guide's "handleState()" to avoid colliding with
// the existing FSM handler below (which is also called handleState()).
// This function's job is only to parse the HTTP request and, if the
// state actually changed, call the real handleState() to drive the
// motors/buzzer. If no "value" arg is given, it just delegates to
// the read-only handleStateStatus() above.
void handleStateRequest()
{
  if (!server.hasArg("value"))
  {
    handleStateStatus();
    return;
  }

  String newState =
    server.arg("value");

  if (
    newState != "NORMAL" &&
    newState != "MILD" &&
    newState != "SEVERE1" &&
    newState != "SEVERE2"
  )
  {
    server.send(
      400,
      "text/plain",
      "Invalid state"
    );
    return;
  }

  if (newState != currentState)
  {
    currentState = newState;

    Serial.print("WiFi State: ");
    Serial.println(currentState);

    handleState();  // <-- calls the FSM handler further down, not itself
  }

  server.sendHeader("Access-Control-Allow-Origin", "*");

  server.send(
    200,
    "text/plain",
    "OK\nSTATE:" + currentState
  );
}


// Returns the latest GPS fix as JSON so the laptop-side Python
// script (or anything else on the network) can pull location data
// over HTTP.
void handleGPSRequest()
{
  if (gps.location.isValid())
  {
    String response =
      "{\"valid\":true,\"latitude\":" +
      String(gps.location.lat(), 6) +
      ",\"longitude\":" +
      String(gps.location.lng(), 6) +
      "}";

    server.sendHeader("Access-Control-Allow-Origin", "*");

    server.send(
      200,
      "application/json",
      response
    );
  }
  else
  {
    server.sendHeader("Access-Control-Allow-Origin", "*");

    server.send(
      200,
      "application/json",
      "{\"valid\":false}"
    );
  }
}


// ============================================================
// MOTOR CONTROL
// ============================================================

void setMotorSpeed(int speedValue)
{
  // Forward direction

  digitalWrite(IN1, HIGH);
  digitalWrite(IN2, LOW);

  digitalWrite(IN3, HIGH);
  digitalWrite(IN4, LOW);


  ledcWrite(
    ENA,
    speedValue
  );

  ledcWrite(
    ENB,
    speedValue
  );
}


// ============================================================
// STOP MOTORS
// ============================================================

void stopMotors()
{
  ledcWrite(
    ENA,
    0
  );

  ledcWrite(
    ENB,
    0
  );


  digitalWrite(IN1, LOW);
  digitalWrite(IN2, LOW);

  digitalWrite(IN3, LOW);
  digitalWrite(IN4, LOW);
}


// ============================================================
// STATE HANDLER (FSM) — drives motors / buzzer
// ============================================================

void handleState()
{
  // Reset hazard

  digitalWrite(
    HAZARD_LED_PIN,
    LOW
  );

  hazardIsOn = false;

  lastHazardToggle = millis();


  // ==========================================================
  // NORMAL
  // ==========================================================

  if (currentState == "NORMAL")
  {
    Serial.println("NORMAL");

    Serial.println("Motor: 100%");

    setMotorSpeed(
      MOTOR_FULL
    );
  }


  // ==========================================================
  // MILD
  // ==========================================================

  else if (currentState == "MILD")
  {
    Serial.println("MILD");

    Serial.println("Motor: 100%");

    Serial.println("Warning: Soft Chirp");

    setMotorSpeed(
      MOTOR_FULL
    );
  }


  // ==========================================================
  // SEVERE1
  // ==========================================================

  else if (currentState == "SEVERE1")
  {
    Serial.println("SEVERE1");

    Serial.println("Motor: 50%");

    Serial.println("Warning: Reduced Speed");

    setMotorSpeed(
      MOTOR_SLOW
    );
  }


  // ==========================================================
  // SEVERE2
  // ==========================================================

  else if (currentState == "SEVERE2")
  {
    Serial.println("SEVERE2");

    Serial.println("Motor: STOP");

    Serial.println("Emergency Warning");


    stopMotors();
  }
}


// ============================================================
// BUZZER ENGINE
// ============================================================

void updateBuzzer()
{
  unsigned long now = millis();


  // ----------------------------------------------------------
  // NORMAL
  // ----------------------------------------------------------

  if (currentState == "NORMAL")
  {
    digitalWrite(
      BUZZER_PIN,
      LOW
    );

    return;
  }


  // ----------------------------------------------------------
  // MILD
  // ----------------------------------------------------------

  if (currentState == "MILD")
  {
    unsigned long cyclePos =
      now % 3000;


    if (cyclePos < 120)
    {
      digitalWrite(
        BUZZER_PIN,
        HIGH
      );
    }
    else
    {
      digitalWrite(
        BUZZER_PIN,
        LOW
      );
    }

    return;
  }


  // ----------------------------------------------------------
  // SEVERE1
  // ----------------------------------------------------------

  if (currentState == "SEVERE1")
  {
    unsigned long cyclePos =
      now % 1000;


    if (
      (cyclePos < 100) ||
      (cyclePos >= 200 && cyclePos < 300)
    )
    {
      digitalWrite(
        BUZZER_PIN,
        HIGH
      );
    }
    else
    {
      digitalWrite(
        BUZZER_PIN,
        LOW
      );
    }

    return;
  }


  // ----------------------------------------------------------
  // SEVERE2
  // ----------------------------------------------------------

  if (currentState == "SEVERE2")
  {
    unsigned long cyclePos =
      now % 200;


    if (cyclePos < 100)
    {
      digitalWrite(
        BUZZER_PIN,
        HIGH
      );
    }
    else
    {
      digitalWrite(
        BUZZER_PIN,
        LOW
      );
    }
  }
}


// ============================================================
// HAZARD LED
// ============================================================

void updateHazardLED()
{
  if (currentState == "SEVERE2")
  {
    unsigned long now =
      millis();


    if (
      now - lastHazardToggle >=
      HAZARD_BLINK_INTERVAL
    )
    {
      hazardIsOn =
        !hazardIsOn;


      digitalWrite(
        HAZARD_LED_PIN,
        hazardIsOn
          ? HIGH
          : LOW
      );


      lastHazardToggle =
        now;
    }
  }
  else
  {
    digitalWrite(
      HAZARD_LED_PIN,
      LOW
    );

    hazardIsOn = false;
  }
}
