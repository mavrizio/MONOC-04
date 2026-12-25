#include <Arduino.h>
#include <Preferences.h>
#include <Update.h>
#include <Wire.h>

constexpr char VERSION[] = "0.3.1";
constexpr uint8_t PCA = 0x40;
constexpr int AXES = 5;
constexpr int OE = 6;
constexpr int LID = 2;
constexpr uint32_t LEASE_MS = 1800;
constexpr uint32_t UPDATE_TIMEOUT_MS = 15000;

struct Limits {
    uint16_t low, center, high, speed, reverse;
};

struct LidLimits {
    uint16_t closed, open;
};

Preferences preferences;
LidLimits lid{0, 0};

bool validLid(int closed, int open) {
    return closed >= 700 && closed <= 2300 && open >= 700 && open <= 2300 && closed != open;
}

bool lidReady() {
    return validLid(lid.closed, lid.open);
}

int lidPosition(int percent) {
    return (lid.closed * (100 - percent) + lid.open * percent + 50) / 100;
}

void lidInfo() {
    Serial.printf("LID %u %u\n", lid.closed, lid.open);
}
Limits limits[AXES];
bool calibrated[AXES]{};
int current[AXES], target[AXES];
int activeAxis = -1;
bool healthy = false;
bool updating = false;
bool restarting = false;
uint32_t traffic = 0, tick = 0, animationStarted = 0;
int animation = 0;
char line[600];
size_t used = 0;
bool overflow = false;

constexpr int MAX_POSES = 64;
constexpr int MAX_MACRO_MS = 600000;
struct MacroPose {
    uint32_t time;
    int16_t axes[AXES];
};
static_assert(sizeof(MacroPose) == 16, "Persisted v1 macro pose size");

Preferences macros;
bool macroStorageReady = false;
MacroPose stagedPoses[MAX_POSES], playingPoses[MAX_POSES];
char stagedCode[16]{};
int stagedCount = 0, expectedPoses = 0;
int playingCount = 0, playingPose = 0;
int segmentStart[AXES], segmentEnd[AXES];
uint32_t segmentTick = 0, segmentTicks = 0;

bool writePca(uint8_t address, const uint8_t *data, size_t count) {
    Wire.beginTransmission(PCA);
    Wire.write(address);
    Wire.write(data, count);
    return Wire.endTransmission() == 0;
}

bool reg(uint8_t address, uint8_t value) {
    return writePca(address, &value, 1);
}

bool pwm(int channel, int on, int off) {
    uint8_t bytes[] = {uint8_t(on), uint8_t(on >> 8), uint8_t(off), uint8_t(off >> 8)};
    return writePca(6 + 4 * channel, bytes, sizeof(bytes));
}

void disableOutputs() {
    digitalWrite(OE, HIGH);
    activeAxis = -1;
    animation = 0;
    expectedPoses = 0;
    for (int i = 0; i <= AXES; ++i) {
        if (!pwm(i, 0, 4096)) healthy = false;
    }
}

bool valid(int low, int center, int high, int speed, int reverse) {
    return low >= 700 && low < center && center < high && high <= 2300 &&
           speed >= 100 && speed <= 2500 && (reverse == 0 || reverse == 1);
}

void axisInfo(int i) {
    const auto &c = limits[i];
    Serial.printf("AXIS %d %u %u %u %u %u %d\n", i, c.low, c.center, c.high, c.speed, c.reverse, calibrated[i]);
}

int position(int axis, int percent) {
    const auto &c = limits[axis];
    if (c.reverse) percent = -percent;
    return c.center + (percent >= 0 ? c.high - c.center : c.center - c.low) * percent / 100;
}

int neutral(int axis) {
    return axis == LID && lidReady() ? lid.open : limits[axis].center;
}

bool arm(int axis) {
    disableOutputs();
    if (!healthy) return false;
    for (int i = 0; i < AXES; ++i) {
        if (axis == -2 && (i == LID ? !lidReady() : !calibrated[i])) return false;
        current[i] = target[i] = neutral(i);
    }
    activeAxis = axis;
    digitalWrite(OE, LOW);
    return true;
}

bool validCode(const char *code) {
    if (*code < 'a' || *code > 'z' || strlen(code) > 15) return false;
    for (; *code; ++code) {
        if ((*code < 'a' || *code > 'z') && (*code < '0' || *code > '9') && *code != '_') return false;
    }
    return true;
}

bool validPose(const MacroPose &pose, int index, uint32_t previousTime) {
    if (pose.time > MAX_MACRO_MS || (index == 0 ? pose.time != 0 : pose.time <= previousTime)) return false;
    for (int i = 0; i < AXES; ++i) {
        if (pose.axes[i] < (i == LID ? 0 : -100) || pose.axes[i] > 100) return false;
    }
    return true;
}

int posePulse(int axis, int percent) {
    return axis == LID ? lidPosition(percent) : position(axis, percent);
}

int stepForAxis(int axis) {
    return max(1, limits[axis].speed / 50);
}

void startSegment(int index) {
    uint32_t duration = index == 0 ? 0 : playingPoses[index].time - playingPoses[index - 1].time;
    segmentTicks = (duration + 19) / 20;
    if (segmentTicks == 0) segmentTicks = 1;
    segmentTick = 0;
    for (int i = 0; i < AXES; ++i) {
        segmentStart[i] = current[i];
        segmentEnd[i] = posePulse(i, playingPoses[index].axes[i]);
        int step = stepForAxis(i);
        uint32_t required = (abs(segmentEnd[i] - segmentStart[i]) + step - 1) / step;
        if (segmentTicks < required) segmentTicks = required;
    }
}

void advanceMacro() {
    if (segmentTick == segmentTicks) {
        if (++playingPose == playingCount) {
            animation = 0;
            return;
        }
        startSegment(playingPose);
    }
    ++segmentTick;
    for (int i = 0; i < AXES; ++i) {
        int32_t delta = segmentEnd[i] - segmentStart[i];
        target[i] = segmentStart[i] + delta * int32_t(segmentTick) / int32_t(segmentTicks);
    }
}

bool playMacro(const char *code) {
    if (activeAxis != -2 || !validCode(code) || !macroStorageReady) return false;
    size_t bytes = macros.getBytesLength(code);
    if (bytes < 2 * sizeof(MacroPose) || bytes > sizeof(playingPoses) || bytes % sizeof(MacroPose)) return false;
    // A failed replacement must leave any running animation intact.
    MacroPose candidate[MAX_POSES];
    if (macros.getBytes(code, candidate, bytes) != bytes) return false;
    int count = bytes / sizeof(MacroPose);
    for (int i = 0; i < count; ++i) {
        if (!validPose(candidate[i], i, i ? candidate[i - 1].time : 0)) return false;
    }
    memcpy(playingPoses, candidate, bytes);
    playingCount = count;
    playingPose = 0;
    startSegment(0);
    animation = 3;
    return true;
}

bool playNamedAnimation(const char *code) {
    if (activeAxis != -2) return false;
    bool blink = !strcmp(code, "blink") || !strcmp(code, "BLINK");
    bool scan = !strcmp(code, "scan") || !strcmp(code, "SCAN");
    if (!blink && !scan) return playMacro(code);
    const char *preset = blink ? "blink" : "scan";
    if (macroStorageReady && macros.isKey(preset)) return playMacro(preset);
    for (int i = 0; i < AXES; ++i) target[i] = neutral(i);
    animation = blink ? 1 : 2;
    animationStarted = millis();
    return true;
}

bool macroCommand(const char *input) {
    char code[16];
    int count, codeEnd, end, ms, values[AXES];
    if (!macroStorageReady || activeAxis != -1) return false;
    if (sscanf(input, "MBEGIN %15s%n %d%n", code, &codeEnd, &count, &end) == 2 &&
        input[codeEnd] == ' ' && !input[end] && validCode(code) && count >= 2 && count <= MAX_POSES) {
        strcpy(stagedCode, code);
        stagedCount = 0;
        expectedPoses = count;
        return true;
    }
    if (sscanf(input, "MPOINT %d %d %d %d %d %d%n", &ms, &values[0], &values[1],
               &values[2], &values[3], &values[4], &end) == 6 &&
        !input[end] && stagedCount < expectedPoses && ms >= 0) {
        MacroPose pose{};
        pose.time = ms;
        for (int i = 0; i < AXES; ++i) {
            if (values[i] < (i == LID ? 0 : -100) || values[i] > 100) return false;
            pose.axes[i] = values[i];
        }
        if (!validPose(pose, stagedCount, stagedCount ? stagedPoses[stagedCount - 1].time : 0)) return false;
        stagedPoses[stagedCount++] = pose;
        return true;
    }
    if (!strcmp(input, "MSAVE") && expectedPoses && stagedCount == expectedPoses) {
        size_t bytes = stagedCount * sizeof(MacroPose);
        expectedPoses = 0;
        return macros.putBytes(stagedCode, stagedPoses, bytes) == bytes;
    }
    if (!strncmp(input, "MDELETE ", 8) && validCode(input + 8)) {
        const char *key = input + 8;
        return !macros.isKey(key) || macros.remove(key);
    }
    return false;
}

int hexDigit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return -1;
}

bool command(char *input) {
    int a, b, c, d, e, f, consumed;
    if (!strcmp(input, "INFO")) {
        Serial.printf("MONOC04 %s 1 %d\n", VERSION, healthy);
        for (int i = 0; i < AXES; ++i) axisInfo(i);
        return true;
    }
    if (!strcmp(input, "PING")) return true;
    if (!strcmp(input, "LIDINFO")) {
        lidInfo();
        return true;
    }
    if (!strcmp(input, "STOP")) {
        disableOutputs();
        if (updating) Update.abort();
        updating = false;
        return true;
    }
    if (updating) {
        if (!strcmp(input, "END")) {
            updating = false;
            restarting = Update.end();
            return restarting;
        }
        if (strncmp(input, "DATA ", 5)) return false;
        const char *hex = input + 5;
        size_t length = strlen(hex);
        uint8_t data[256];
        if (!length || length % 2 || length > sizeof(data) * 2) return false;
        for (size_t i = 0; i < length / 2; ++i) {
            int high = hexDigit(hex[i * 2]), low = hexDigit(hex[i * 2 + 1]);
            if (high < 0 || low < 0) return false;
            data[i] = (high << 4) | low;
        }
        return Update.write(data, length / 2) == length / 2;
    }
    if (sscanf(input, "UPDATE %d%n", &a, &consumed) == 1 && !input[consumed] && a > 0) {
        disableOutputs();
        updating = Update.begin(a);
        return updating;
    }
    if (input[0] == 'M' && strncmp(input, "MOVE ", 5)) return macroCommand(input);
    if (!healthy) return false;
    if (sscanf(input, "POSE %d %d %d %d %d%n", &a, &b, &c, &d, &e, &consumed) == 5 &&
        !input[consumed] && activeAxis == -2) {
        int values[] = {a, b, c, d, e};
        for (int i = 0; i < AXES; ++i) {
            if (values[i] < (i == LID ? 0 : -100) || values[i] > 100) return false;
        }
        animation = 0;
        for (int i = 0; i < AXES; ++i) target[i] = posePulse(i, values[i]);
        return true;
    }
    if (sscanf(input, "LIDCAL %d %d%n", &a, &b, &consumed) == 2 &&
        !input[consumed] && activeAxis == -1 && validLid(a, b)) {
        LidLimits value{uint16_t(a), uint16_t(b)};
        if (preferences.putBytes("lid", &value, sizeof(value)) != sizeof(value)) return false;
        lid = value;
        lidInfo();
        return true;
    }
    if (sscanf(input, "LIDMOVE %d%n", &a, &consumed) == 1 && !input[consumed] &&
        a >= 0 && a <= 100 && lidReady() && (activeAxis == LID || activeAxis == -2)) {
        animation = 0;
        target[LID] = lidPosition(a);
        return true;
    }
    if (!strcmp(input, "ARM ALL")) return arm(-2);
    if (sscanf(input, "ARM %d%n", &a, &consumed) == 1 && !input[consumed] && a >= 0 && a < AXES) return arm(a);
    if (sscanf(input, "CAL %d %d %d %d %d %d%n", &a, &b, &c, &d, &e, &f, &consumed) == 6 &&
        !input[consumed] && a >= 0 && a < AXES && valid(b, c, d, e, f) && activeAxis == -1) {
        Limits value{uint16_t(b), uint16_t(c), uint16_t(d), uint16_t(e), uint16_t(f)};
        char key[] = {'a', char('0' + a), 0};
        if (preferences.putBytes(key, &value, sizeof(value)) != sizeof(value)) return false;
        limits[a] = value;
        calibrated[a] = true;
        axisInfo(a);
        return true;
    }
    if (sscanf(input, "MOVE %d %d%n", &a, &b, &consumed) == 2 && !input[consumed] &&
        a >= 0 && a < AXES && b >= -100 && b <= 100 && (activeAxis == a || activeAxis == -2)) {
        if (a == LID && lidReady()) return false;
        animation = 0;
        target[a] = position(a, b);
        return true;
    }
    if (sscanf(input, "LED %d%n", &a, &consumed) == 1 && !input[consumed] &&
        activeAxis != -1 && (a == 0 || a == 1)) {
        if (pwm(AXES, a ? 4096 : 0, a ? 0 : 4096)) return true;
        healthy = false;
        disableOutputs();
        return false;
    }
    if (!strcmp(input, "NEUTRAL") && activeAxis != -1) {
        animation = 0;
        for (int i = 0; i < AXES; ++i) target[i] = neutral(i);
        return true;
    }
    if (!strncmp(input, "PLAY ", 5)) return playNamedAnimation(input + 5);
    return false;
}

void setup() {
    pinMode(OE, OUTPUT);
    digitalWrite(OE, HIGH);
    Serial.begin(115200);
    Wire.begin(4, 5, 100000);
    Wire.setTimeOut(20);
    healthy = reg(0, 0x30) && reg(0xfe, 121) && reg(1, 0x04) && reg(0, 0x20);
    delay(1);
    disableOutputs();
    preferences.begin("monoc-v1", false);
    macroStorageReady = macros.begin("monoc-macro-v1", false);
    for (int i = 0; i < AXES; ++i) {
        limits[i] = {1450, 1500, 1550, 500, 0};
        char key[] = {'a', char('0' + i), 0};
        Limits value{};
        if (preferences.getBytesLength(key) == sizeof(value) &&
            preferences.getBytes(key, &value, sizeof(value)) == sizeof(value) &&
            valid(value.low, value.center, value.high, value.speed, value.reverse)) {
            limits[i] = value;
            calibrated[i] = true;
        }
    }
    LidLimits value{};
    if (preferences.getBytesLength("lid") == sizeof(value) &&
        preferences.getBytes("lid", &value, sizeof(value)) == sizeof(value) &&
        validLid(value.closed, value.open)) {
        lid = value;
    }
}

void loop() {
    for (int count = 0; count < 600 && Serial.available(); ++count) {
        char ch = Serial.read();
        if (ch == '\r') continue;
        if (ch != '\n') {
            if (used < sizeof(line) - 1) line[used++] = ch;
            else overflow = true;
            continue;
        }
        line[used] = 0;
        bool ok = !overflow && command(line);
        if (ok) traffic = millis();
        Serial.println(ok ? "OK" : "ERR");
        used = 0;
        overflow = false;
        if (restarting) {
            delay(300);
            ESP.restart();
        }
    }
    uint32_t now = millis();
    if (updating && now - traffic > UPDATE_TIMEOUT_MS) {
        Update.abort();
        updating = false;
    }
    if (activeAxis == -1) return;
    if (now - traffic > LEASE_MS) {
        disableOutputs();
        return;
    }
    if (now - tick < 20) return;
    tick = now;
    uint32_t elapsed = now - animationStarted;
    if (animation == 3) {
        advanceMacro();
    } else if (animation == 1) {
        if (target[LID] == lid.open && current[LID] != lid.closed) {
            target[LID] = lid.closed;
        } else if (current[LID] == lid.closed) {
            target[LID] = lid.open;
            animation = 0;
        }
    } else if (animation == 2) {
        int phase = elapsed < 900 ? -55 : elapsed < 2300 ? 55 : 0;
        target[0] = position(0, phase);
        target[4] = position(4, phase / 2);
        if (elapsed >= 3300) animation = 0;
    }
    for (int i = 0; i < AXES; ++i) {
        if (activeAxis >= 0 && activeAxis != i) continue;
        int step = stepForAxis(i);
        current[i] += constrain(target[i] - current[i], -step, step);
        if (!pwm(i, 0, (current[i] * 4096 + 10000) / 20000)) {
            healthy = false;
            disableOutputs();
            break;
        }
    }
}
