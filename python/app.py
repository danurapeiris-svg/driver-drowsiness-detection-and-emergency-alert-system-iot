from scipy.spatial import distance
from imutils import face_utils
import imutils
import dlib
import cv2
import requests
import time
import numpy as np
import http.client


# ============================================================
# ESP32-CAM SETTINGS
# ============================================================

ESP32_CAM_IP = ""
ESP32_CAM_PORT = 
ESP32_CAM_STREAM = ""


# ============================================================
# EYE ASPECT RATIO
# ============================================================

def eye_aspect_ratio(eye):
    A = distance.euclidean(eye[1], eye[5])
    B = distance.euclidean(eye[2], eye[4])
    C = distance.euclidean(eye[0], eye[3])

    C = max(C, 1e-6)

    ear = (A + B) / (2.0 * C)

    return ear


# ============================================================
# HEAD PITCH
# ============================================================

def get_head_pitch(shape, frame_size):
    image_points = np.array([
        shape[30],  # Nose tip
        shape[8],   # Chin
        shape[36],  # Left eye
        shape[45],  # Right eye
        shape[48],  # Left mouth
        shape[54],  # Right mouth
    ], dtype="double")

    model_points = np.array([
        (0.0, 0.0, 0.0),
        (0.0, -330.0, -65.0),
        (-225.0, 170.0, -135.0),
        (225.0, 170.0, -135.0),
        (-150.0, -150.0, -125.0),
        (150.0, -150.0, -125.0),
    ])

    focal_length = frame_size[1]

    center = (frame_size[1] / 2, frame_size[0] / 2)

    camera_matrix = np.array([
        [focal_length, 0, center[0]],
        [0, focal_length, center[1]],
        [0, 0, 1]
    ], dtype="double")

    dist_coeffs = np.zeros((4, 1))

    success, rotation_vector, translation_vector = cv2.solvePnP(
        model_points,
        image_points,
        camera_matrix,
        dist_coeffs,
        flags=cv2.SOLVEPNP_ITERATIVE
    )

    if not success:
        return 0.0

    rotation_matrix, _ = cv2.Rodrigues(rotation_vector)

    sy = np.sqrt(rotation_matrix[0, 0] ** 2 + rotation_matrix[1, 0] ** 2)

    pitch = np.arctan2(-rotation_matrix[2, 0], sy) * (180.0 / np.pi)

    return pitch


# ============================================================
# STATE LEVEL
# ============================================================

def get_level(elapsed, mild_threshold, severe1=3.0, severe2=8.0):
    if elapsed is None:
        return "NORMAL"

    if elapsed >= severe2:
        return "SEVERE2"

    elif elapsed >= severe1:
        return "SEVERE1"

    elif elapsed >= mild_threshold:
        return "MILD"

    else:
        return "NORMAL"


SEVERITY_ORDER = {
    "NORMAL": 0,
    "MILD": 1,
    "SEVERE1": 2,
    "SEVERE2": 3
}


def worse_state(a, b):
    return a if SEVERITY_ORDER[a] >= SEVERITY_ORDER[b] else b


# ============================================================
# CONNECT TO ESP32 DEVKIT VIA Wi-Fi
# ============================================================

ESP32_DEVKIT_IP = ""

print("Connecting to ESP32 DevKit via Wi-Fi...")

try:
    response = requests.get(f"http://{ESP32_DEVKIT_IP}/", timeout=5)

    if response.status_code == 200:
        print("ESP32 DevKit connected successfully!")
        print(response.text)
    else:
        print("ERROR: ESP32 DevKit returned status:", response.status_code)
        exit()

except requests.RequestException as e:
    print("ERROR: Could not connect to ESP32 DevKit")
    print(e)
    exit()

# ============================================================
# THRESHOLDS
# ============================================================

MILD = 1.5
SEVERE1 = 3.0
SEVERE2 = 8.0

EAR_THRESH = 0.25

PITCH_THRESH = 15.0


# ============================================================
# DLIB FACE DETECTOR
# ============================================================

detect = dlib.get_frontal_face_detector()

predict = dlib.shape_predictor("models/shape_predictor_68_face_landmarks.dat")

(lStart, lEnd) = face_utils.FACIAL_LANDMARKS_68_IDXS["left_eye"]
(rStart, rEnd) = face_utils.FACIAL_LANDMARKS_68_IDXS["right_eye"]


# ============================================================
# CONNECT TO ESP32-CAM
# ============================================================

print("Connecting to ESP32-CAM...")
print(f"http://{ESP32_CAM_IP}:{ESP32_CAM_PORT}{ESP32_CAM_STREAM}")

try:
    connection = http.client.HTTPConnection(ESP32_CAM_IP, ESP32_CAM_PORT, timeout=10)

    connection.request(
        "GET",
        ESP32_CAM_STREAM,
        headers={
            "User-Agent": "Python-Driver-Drowsiness",
            "Accept": "*/*"
        }
    )

    camera_response = connection.getresponse()

    print("ESP32-CAM HTTP Status:", camera_response.status)
    print("Content-Type:", camera_response.getheader("Content-Type"))

    if camera_response.status != 200:
        print("ERROR: Could not connect to ESP32-CAM")
        connection.close()
        exit()

    print("ESP32-CAM connected successfully!")
    print("Starting drowsiness detection...")

except Exception as e:
    print("ERROR connecting to ESP32-CAM:")
    print(e)
    exit()


# ============================================================
# TIMERS / STATE
# ============================================================

eyes_closed_start = None
head_droop_start = None

mild_chirped = False

current_state = "NORMAL"

gps_sent = False


# ============================================================
# LAST KNOWN VALUES
# ============================================================

last_ear = None
last_pitch = None

face_detected = False


# ============================================================
# MJPEG BUFFER
# ============================================================

buffer = b""


# ============================================================
# MAIN LOOP
# ============================================================

try:
    while True:

        # ----------------------------------------------------
        # RECEIVE DATA FROM ESP32-CAM
        # ----------------------------------------------------

        data = camera_response.read(4096)

        if not data:
            print("ERROR: Failed to receive frame data.")
            break

        buffer += data

        # ----------------------------------------------------
        # EXTRACT JPEG FRAME
        # ----------------------------------------------------

        while True:
            start = buffer.find(b"\xff\xd8")

            if start == -1:
                break

            end = buffer.find(b"\xff\xd9", start + 2)

            if end == -1:
                break

            jpg = buffer[start:end + 2]

            buffer = buffer[end + 2:]

            # ------------------------------------------------
            # DECODE JPEG
            # ------------------------------------------------

            frame = cv2.imdecode(np.frombuffer(jpg, dtype=np.uint8), cv2.IMREAD_COLOR)

            if frame is None:
                continue

            # ------------------------------------------------
            # RESIZE
            # ------------------------------------------------

            frame = imutils.resize(frame, width=450)

            # ------------------------------------------------
            # GRAYSCALE
            # ------------------------------------------------

            gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)

            # ------------------------------------------------
            # FACE DETECTION
            # ------------------------------------------------

            subjects = detect(gray, 0)

            # =================================================
            # NO FACE
            # =================================================

            if len(subjects) == 0:
                eyes_closed_start = None
                head_droop_start = None
                mild_chirped = False

                eyes_level = "NORMAL"
                head_level = "NORMAL"

                face_detected = False

            # =================================================
            # FACE DETECTED
            # =================================================

            else:
                subject = subjects[0]

                shape = predict(gray, subject)

                shape = face_utils.shape_to_np(shape)

                # ------------------------------------------------
                # EYES
                # ------------------------------------------------

                leftEye = shape[lStart:lEnd]
                rightEye = shape[rStart:rEnd]

                leftEAR = eye_aspect_ratio(leftEye)
                rightEAR = eye_aspect_ratio(rightEye)

                ear = (leftEAR + rightEAR) / 2.0

                # ------------------------------------------------
                # HEAD PITCH
                # ------------------------------------------------

                pitch = get_head_pitch(shape, frame.shape)

                # ------------------------------------------------
                # DRAW EYES
                # ------------------------------------------------

                cv2.drawContours(frame, [cv2.convexHull(leftEye)], -1, (0, 255, 0), 1)
                cv2.drawContours(frame, [cv2.convexHull(rightEye)], -1, (0, 255, 0), 1)

                # ------------------------------------------------
                # UPDATE VALUES
                # ------------------------------------------------

                last_ear = ear
                last_pitch = pitch

                face_detected = True

                # =================================================
                # EYES TIMER
                # =================================================

                if ear < EAR_THRESH:
                    if eyes_closed_start is None:
                        eyes_closed_start = time.time()

                    eyes_elapsed = time.time() - eyes_closed_start

                else:
                    eyes_closed_start = None
                    eyes_elapsed = None

                # =================================================
                # HEAD DROOP TIMER
                # =================================================

                if pitch > PITCH_THRESH:
                    if head_droop_start is None:
                        head_droop_start = time.time()

                    head_elapsed = time.time() - head_droop_start

                else:
                    head_droop_start = None
                    head_elapsed = None

                # =================================================
                # DETERMINE LEVEL
                # =================================================

                eyes_level = get_level(eyes_elapsed, MILD, SEVERE1, SEVERE2)
                head_level = get_level(head_elapsed, MILD, SEVERE1, SEVERE2)

            # =================================================
            # DETERMINE FINAL STATE
            # =================================================

            new_state = worse_state(eyes_level, head_level)

            # =================================================
            # STATE CHANGE
            # =================================================

            if new_state != current_state:
                print(f"State change: {current_state} -> {new_state}")

                try:
                    devkit_response = requests.get(
                        f"http://{ESP32_DEVKIT_IP}/state",
                        params={"value": new_state},
                        timeout=2
                    )

                    if devkit_response.status_code == 200:
                        print("ESP32 DevKit:", devkit_response.text)
                    else:
                        print("ESP32 DevKit error:", devkit_response.status_code)

                except requests.RequestException as e:
                    print("ERROR sending state to ESP32 DevKit:", e)

                current_state = new_state

            # =================================================
            # DISPLAY INFORMATION
            # =================================================

            ear_text = f"{last_ear:.2f}" if last_ear is not None else "N/A"
            pitch_text = f"{last_pitch:.1f}" if last_pitch is not None else "N/A"
            face_text = "DETECTED" if face_detected else "NOT DETECTED"

            face_color = (0, 255, 0) if face_detected else (0, 0, 255)

            frame_height = frame.shape[0]

            # ------------------------------------------------
            # EAR / PITCH
            # ------------------------------------------------

            cv2.putText(
                frame,
                f"EAR: {ear_text} Pitch: {pitch_text}",
                (10, frame_height - 10),
                cv2.FONT_HERSHEY_SIMPLEX,
                0.5,
                (255, 255, 0),
                1
            )

            # ------------------------------------------------
            # FACE STATUS
            # ------------------------------------------------

            cv2.putText(
                frame,
                f"Face: {face_text}",
                (10, 60),
                cv2.FONT_HERSHEY_SIMPLEX,
                0.6,
                face_color,
                2
            )

            # ------------------------------------------------
            # CURRENT STATE
            # ------------------------------------------------

            color = {
                "NORMAL": (0, 255, 0),
                "MILD": (0, 255, 255),
                "SEVERE1": (0, 165, 255),
                "SEVERE2": (0, 0, 255)
            }[current_state]

            cv2.putText(
                frame,
                f"STATE: {current_state}",
                (10, 30),
                cv2.FONT_HERSHEY_SIMPLEX,
                0.8,
                color,
                2
            )

            # ------------------------------------------------
            # SHOW CAMERA
            # ------------------------------------------------

            cv2.imshow("Driver Drowsiness Detection - ESP32-CAM", frame)

            # ------------------------------------------------
            # Q = STOP
            # ------------------------------------------------

            key = cv2.waitKey(1) & 0xFF

            if key == ord("q"):
                raise KeyboardInterrupt


except KeyboardInterrupt:
    print("System stopped by user.")

except Exception as e:
    print("ERROR:")
    print(type(e).__name__, e)

finally:
    print("Cleaning up...")

    try:
        connection.close()
    except:
        pass

    cv2.destroyAllWindows()

    print("System closed.")