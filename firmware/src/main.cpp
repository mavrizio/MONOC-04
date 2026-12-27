#include <Arduino.h>
#include <Preferences.h>
#include <Update.h>
#include <Wire.h>

constexpr char VERSION[] = "0.5.4";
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
bool releaseAfterAnimation = false, servosReleased = false;
char line[600];
size_t used = 0;
bool overflow = false;

constexpr int MAX_POSES = 64;
constexpr int MAX_MACRO_MS = 600000;
struct MacroPose {
    uint32_t time;
    int16_t axes[AXES];
    int8_t pupil;
    uint8_t reserved;
};
static_assert(sizeof(MacroPose) == 16, "Persisted macro pose size");
struct MacroRecord {
    uint32_t version;
    MacroPose poses[MAX_POSES];
};
static_assert(offsetof(MacroRecord, poses) == 4, "Persisted macro header size");

Preferences macros;
bool macroStorageReady = false;
MacroRecord stagedMacro{};
MacroPose playingPoses[MAX_POSES];
bool stagedPreview = false, loopMacro = false;
char stagedCode[16]{};
int stagedCount = 0, expectedPoses = 0;
int playingCount = 0, playingPose = 0;
int segmentStart[AXES], segmentEnd[AXES];
uint32_t segmentTick = 0, segmentTicks = 0, macroTime = 0;
int lastTimelinePupil = -1;

constexpr uint8_t MAX_PLAYLIST = 8;
constexpr uint16_t MAX_AUTOPLAY_SECONDS = 3600;
constexpr char AUTOPLAY_KEY[] = "autoplay-v1";

struct AutoplayConfig {
    uint16_t seconds;
    uint8_t enabled;
    uint8_t count;
    char codes[MAX_PLAYLIST][16];
};

AutoplayConfig autoplay{30, 0, 1, {"blink"}};
bool autonomous = false, autoPlaying = false;
uint8_t playlistIndex = 0;
uint32_t waitStarted = 0;

constexpr char STARTUP_KEY[] = "startup-v1";
constexpr uint32_t STARTUP_DELAY_MS = 2000;

struct StartupConfig {
    uint8_t enabled;
    char code[16];
};

StartupConfig startup{0, "blink"};
bool startupPending = false, startupPlaying = false;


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

void clearMotion() {
    activeAxis = -1;
    releaseAfterAnimation = false;
    servosReleased = false;
    animation = 0;
    expectedPoses = 0;
}

bool servoChannelsOff() {
    // Auto-increment from LED0_ON_L through LED4_OFF_H. CH5 is untouched.
    uint8_t bytes[AXES * 4]{};
    for (int i = 0; i < AXES; ++i) bytes[i * 4 + 3] = 0x10;
    return writePca(6, bytes, sizeof(bytes));
}

void disableOutputs() {
    digitalWrite(OE, HIGH);
    clearMotion();
    lastTimelinePupil = -1;
    if (!servoChannelsOff()) healthy = false;
    // Leave the active-low pupil set to off when OE is eventually released.
    if (!pwm(AXES, 4096, 0)) healthy = false;
}

bool stopServos() {
    clearMotion();
    if (!healthy || !servoChannelsOff()) {
        healthy = false;
        disableOutputs();
        return false;
    }
    // CH0–CH4 are now static low. Keep CH5 under its own PWM control.
    digitalWrite(OE, LOW);
    return true;
}

bool axesSettled() {
    for (int i = 0; i < AXES; ++i) {
        if (current[i] != target[i]) return false;
    }
    return true;
}

void releaseServos() {
    servosReleased = stopServos();
}

bool setLedLevel(int level) {
    if (pwm(AXES, level ? 4096 : 0, level ? 0 : 4096)) return true;
    healthy = false;
    disableOutputs();
    return false;
}

bool setTimelinePupil(int pupil) {
    if (pupil < 0 || pupil == lastTimelinePupil) return true;
    // The pupil on MONOC is active low, like the app's LED buttons.
    if (!setLedLevel(pupil ? 0 : 1)) return false;
    lastTimelinePupil = pupil;
    return true;
}

void holdPose() {
    animation = 0;
    releaseAfterAnimation = false;
    expectedPoses = 0;
    for (int i = 0; i < AXES; ++i) target[i] = current[i];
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

bool allAxesCalibrated() {
    if (!lidReady()) return false;
    for (int i = 0; i < AXES; ++i) {
        if (i != LID && !calibrated[i]) return false;
    }
    return true;
}

bool arm(int axis) {
    if (!stopServos() || (axis == -2 && !allAxesCalibrated())) return false;
    for (int i = 0; i < AXES; ++i) {
        current[i] = target[i] = neutral(i);
    }
    activeAxis = axis;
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
    if (pose.pupil < -1 || pose.pupil > 1) return false;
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
        ++playingPose;
        if (playingPose == playingCount) {
            if (!loopMacro) {
                animation = 0;
                return;
            }
            playingPose = 0;
        }
        startSegment(playingPose);
    }
    ++segmentTick;
    for (int i = 0; i < AXES; ++i) {
        int32_t delta = segmentEnd[i] - segmentStart[i];
        target[i] = segmentStart[i] + delta * int32_t(segmentTick) / int32_t(segmentTicks);
    }
    if (playingPose == 0) {
        macroTime = 0;
    } else {
        uint32_t start = playingPoses[playingPose - 1].time;
        uint32_t duration = playingPoses[playingPose].time - start;
        macroTime = start + uint64_t(duration) * segmentTick / segmentTicks;
    }
    if (segmentTick == segmentTicks) setTimelinePupil(playingPoses[playingPose].pupil);
}

enum class EndPose { Hold, Release };

void launchMacro(const MacroPose *poses, int count, bool repeat, EndPose endPose) {
    memcpy(playingPoses, poses, count * sizeof(MacroPose));
    playingCount = count;
    playingPose = 0;
    macroTime = 0;
    loopMacro = repeat;
    startSegment(0);
    animation = 3;
    releaseAfterAnimation = endPose == EndPose::Release;
}

bool playMacro(const char *code) {
    if (activeAxis != -2 || !validCode(code) || !macroStorageReady) return false;
    size_t bytes = macros.getBytesLength(code);
    bool legacy = bytes % sizeof(MacroPose) == 0;
    size_t header = legacy ? 0 : offsetof(MacroRecord, poses);
    if (bytes < header + 2 * sizeof(MacroPose) || bytes > header + sizeof(playingPoses) ||
        (bytes - header) % sizeof(MacroPose)) return false;
    // Validate a replacement before touching the running animation.
    MacroRecord candidate{};
    auto *destination = legacy ? static_cast<void *>(candidate.poses) : static_cast<void *>(&candidate);
    if (macros.getBytes(code, destination, bytes) != bytes || (!legacy && candidate.version != 2)) return false;
    int count = (bytes - header) / sizeof(MacroPose);
    for (int i = 0; i < count; ++i) {
        if (legacy) candidate.poses[i].pupil = -1;
        if (!validPose(candidate.poses[i], i, i ? candidate.poses[i - 1].time : 0)) return false;
    }
    launchMacro(candidate.poses, count, false, EndPose::Release);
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
    releaseAfterAnimation = true;
    animationStarted = millis();
    return true;
}

bool validAutoplay(const AutoplayConfig &config) {
    if (config.enabled > 1 || config.seconds == 0 || config.seconds > MAX_AUTOPLAY_SECONDS ||
        config.count > MAX_PLAYLIST || (config.enabled && config.count == 0)) return false;
    for (int i = 0; i < config.count; ++i) {
        const auto &code = config.codes[i];
        if (!memchr(code, '\0', sizeof(code)) || !validCode(code)) return false;
    }
    return true;
}

bool animationAvailable(const char *code) {
    return !strcmp(code, "blink") || !strcmp(code, "scan") ||
           (macroStorageReady && macros.isKey(code));
}

bool playlistAvailable(const AutoplayConfig &config) {
    for (int i = 0; i < config.count; ++i) {
        if (!animationAvailable(config.codes[i])) return false;
    }
    return true;
}

bool validStartup(const StartupConfig &config) {
    return config.enabled <= 1 && memchr(config.code, '\0', sizeof(config.code)) && validCode(config.code);
}

void startupInfo() {
    Serial.printf("STARTUP %u %s\n", startup.enabled, startup.code);
}

bool startupCommand(const char *input) {
    if (!strcmp(input, "BOOT GET")) {
        startupInfo();
        return true;
    }
    if (autonomous || activeAxis != -1) return false;
    int enabled, end;
    StartupConfig next{};
    if (sscanf(input, "BOOT SET %d %15s%n", &enabled, next.code, &end) != 2 ||
        input[end] || enabled < 0 || enabled > 1) return false;
    next.enabled = enabled;
    if (!validStartup(next) || (next.enabled && !animationAvailable(next.code)) ||
        preferences.putBytes(STARTUP_KEY, &next, sizeof(next)) != sizeof(next)) return false;
    startup = next;
    startupInfo();
    return true;
}

bool storeAutoplay(const AutoplayConfig &config) {
    if (preferences.putBytes(AUTOPLAY_KEY, &config, sizeof(config)) != sizeof(config)) return false;
    autoplay = config;
    return true;
}

void takeControl() {
    autonomous = false;
    autoPlaying = false;
    startupPending = false;
    startupPlaying = false;
    stopServos();
}

bool startAutoplay() {
    if (!stopServos()) return false;
    autonomous = true;
    autoPlaying = false;
    startupPending = false;
    startupPlaying = false;
    playlistIndex = 0;
    waitStarted = millis();
    return true;
}

void autoplayInfo() {
    Serial.printf("AUTOPLAY %u %u %u ", autoplay.enabled, autoplay.seconds,
                  autonomous ? (autoPlaying || startupPlaying ? 2 : 1) : 0);
    if (!autoplay.count) Serial.print("-");
    for (int i = 0; i < autoplay.count; ++i) {
        Serial.printf("%s%s", i ? "," : "", autoplay.codes[i]);
    }
    Serial.println();
}

bool parsePlaylist(char *list, AutoplayConfig &config) {
    if (!strcmp(list, "-")) return true;
    while (*list) {
        if (config.count == MAX_PLAYLIST) return false;
        char *next = strchr(list, ',');
        if (next) *next = 0;
        if (!validCode(list)) return false;
        strcpy(config.codes[config.count++], list);
        if (!next) return true;
        list = next + 1;
    }
    return false;
}

bool autoplayCommand(const char *input) {
    if (!strcmp(input, "AUTO GET")) {
        autoplayInfo();
        return true;
    }
    if (!strcmp(input, "AUTO TAKE")) {
        takeControl();
        return true;
    }
    if (!strcmp(input, "AUTO RUN") && autoplay.enabled && healthy && allAxesCalibrated() &&
        playlistAvailable(autoplay)) {
        return startAutoplay();
    }
    int enabled, seconds, end;
    char list[MAX_PLAYLIST * 16];
    if (autonomous || activeAxis != -1) return false;
    if (sscanf(input, "AUTO SET %d %d %127s%n", &enabled, &seconds, list, &end) != 3 ||
        input[end] || enabled < 0 || enabled > 1 || seconds < 1 || seconds > MAX_AUTOPLAY_SECONDS) return false;
    AutoplayConfig config{};
    config.enabled = enabled;
    config.seconds = seconds;
    if (!parsePlaylist(list, config) || !validAutoplay(config) ||
        (config.enabled && !playlistAvailable(config)) || !storeAutoplay(config)) return false;
    autoplayInfo();
    return true;
}

void finishStartup(uint32_t now) {
    startupPlaying = false;
    autonomous = autoplay.enabled;
    waitStarted = now;
}

void serviceAutoplay(uint32_t now) {
    if (!autonomous || !healthy || !allAxesCalibrated()) return;
    if (startupPending) {
        if (now - waitStarted < STARTUP_DELAY_MS) return;
        startupPending = false;
        if (animationAvailable(startup.code) && arm(-2) && playNamedAnimation(startup.code)) {
            startupPlaying = true;
        } else {
            stopServos();
            finishStartup(now);
        }
        return;
    }
    if (startupPlaying) {
        if (!animation && axesSettled()) finishStartup(now);
        return;
    }
    if (!autoplay.enabled) return;
    if (autoPlaying) {
        if (animation || !axesSettled()) return;
        autoPlaying = false;
        waitStarted = now;
        return;
    }
    if (now - waitStarted < uint32_t(autoplay.seconds) * 1000) return;
    waitStarted = now;
    if (activeAxis == -1) {
        if (servosReleased) {
            // Resume from the last commanded pose without touching the pupil channel.
            activeAxis = -2;
            servosReleased = false;
        } else if (!arm(-2)) {
            return;
        }
    }
    // A missing or unreadable macro must not block other entries.
    for (int i = 0; i < autoplay.count; ++i) {
        const char *code = autoplay.codes[playlistIndex];
        playlistIndex = (playlistIndex + 1) % autoplay.count;
        if (playNamedAnimation(code)) {
            autoPlaying = true;
            return;
        }
    }
    stopServos();
}

bool stagePoint(const char *input, bool preview) {
    if (stagedPreview != preview || stagedCount >= expectedPoses) return false;
    int ms, values[AXES], pupil = -1, end;
    int fields = sscanf(input, "%d %d %d %d %d %d%n %d%n", &ms, &values[0], &values[1],
                        &values[2], &values[3], &values[4], &end, &pupil, &end);
    if ((fields != 6 && fields != 7) || input[end] || ms < 0 || pupil < -1 || pupil > 1) return false;
    MacroPose pose{};
    pose.time = ms;
    pose.pupil = pupil;
    for (int i = 0; i < AXES; ++i) {
        if (values[i] < (i == LID ? 0 : -100) || values[i] > 100) return false;
        pose.axes[i] = values[i];
    }
    if (!validPose(pose, stagedCount, stagedCount ? stagedMacro.poses[stagedCount - 1].time : 0)) return false;
    stagedMacro.poses[stagedCount++] = pose;
    return true;
}

bool macroCommand(const char *input) {
    char code[16];
    int count, codeEnd, end;
    if (!macroStorageReady || activeAxis != -1) return false;
    if (sscanf(input, "MBEGIN %15s%n %d%n", code, &codeEnd, &count, &end) == 2 &&
        input[codeEnd] == ' ' && !input[end] && validCode(code) && count >= 2 && count <= MAX_POSES) {
        strcpy(stagedCode, code);
        stagedCount = 0;
        expectedPoses = count;
        stagedPreview = false;
        return true;
    }
    if (!strncmp(input, "MPOINT ", 7)) return stagePoint(input + 7, false);
    if (!strcmp(input, "MSAVE") && !stagedPreview && expectedPoses && stagedCount == expectedPoses) {
        stagedMacro.version = 2;
        size_t bytes = offsetof(MacroRecord, poses) + stagedCount * sizeof(MacroPose);
        expectedPoses = 0;
        return macros.putBytes(stagedCode, &stagedMacro, bytes) == bytes;
    }
    if (!strncmp(input, "MDELETE ", 8) && validCode(input + 8)) {
        const char *key = input + 8;
        return !macros.isKey(key) || macros.remove(key);
    }
    return false;
}

bool previewCommand(const char *input) {
    if (activeAxis != -2) return false;
    int count, end, repeat;
    if (sscanf(input, "TBEGIN %d%n", &count, &end) == 1 && !input[end] &&
        count >= 2 && count <= MAX_POSES) {
        holdPose();
        stagedCount = 0;
        expectedPoses = count;
        stagedPreview = true;
        return true;
    }
    if (!strncmp(input, "TPOINT ", 7)) return stagePoint(input + 7, true);
    if (sscanf(input, "TPLAY %d%n", &repeat, &end) == 1 && !input[end] &&
        (repeat == 0 || repeat == 1) && stagedPreview && expectedPoses && stagedCount == expectedPoses) {
        launchMacro(stagedMacro.poses, stagedCount, repeat != 0, EndPose::Hold);
        expectedPoses = 0;
        return true;
    }
    if (!strcmp(input, "THALT")) {
        holdPose();
        return true;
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
    if (!strcmp(input, "STATE")) {
        Serial.printf("MOTION %d %d\n", activeAxis, servosReleased);
        return true;
    }
    if (!strcmp(input, "LIDINFO")) {
        lidInfo();
        return true;
    }
    if (!strcmp(input, "STOP")) {
        if (updating) Update.abort();
        updating = false;
        takeControl();
        if (!autoplay.enabled) return true;
        AutoplayConfig stopped = autoplay;
        stopped.enabled = 0;
        return storeAutoplay(stopped);
    }
    if (updating) {
        if (!strcmp(input, "END")) {
            updating = false;
            restarting = Update.end();
            if (!restarting) stopServos();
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
    if (!strncmp(input, "AUTO ", 5)) return autoplayCommand(input);
    if (!strncmp(input, "BOOT ", 5)) return startupCommand(input);
    if (autonomous) return false;
    if (sscanf(input, "UPDATE %d%n", &a, &consumed) == 1 && !input[consumed] && a > 0) {
        disableOutputs();
        updating = Update.begin(a);
        if (!updating) stopServos();
        return updating;
    }
    if (input[0] == 'M' && strncmp(input, "MOVE ", 5)) return macroCommand(input);
    if (!healthy) return false;
    if (!strcmp(input, "TSTATUS")) {
        Serial.printf("TIMELINE %d %lu\n", animation == 3, (unsigned long)macroTime);
        return true;
    }
    if (input[0] == 'T') return previewCommand(input);
    int pupil = -1;
    int poseFields = sscanf(input, "POSE %d %d %d %d %d%n %d%n", &a, &b, &c, &d, &e, &consumed, &pupil, &consumed);
    if ((poseFields == 5 || poseFields == 6) && !input[consumed] &&
        activeAxis == -2 && pupil >= -1 && pupil <= 1) {
        int values[] = {a, b, c, d, e};
        for (int i = 0; i < AXES; ++i) {
            if (values[i] < (i == LID ? 0 : -100) || values[i] > 100) return false;
        }
        animation = 0;
        releaseAfterAnimation = false;
        for (int i = 0; i < AXES; ++i) target[i] = posePulse(i, values[i]);
        return setTimelinePupil(pupil);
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
        releaseAfterAnimation = false;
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
        releaseAfterAnimation = false;
        target[a] = position(a, b);
        return true;
    }
    if (sscanf(input, "LED %d%n", &a, &consumed) == 1 && !input[consumed] &&
        (a == 0 || a == 1)) {
        lastTimelinePupil = -1;
        return setLedLevel(a);
    }
    if (!strcmp(input, "NEUTRAL") && activeAxis != -1) {
        animation = 0;
        releaseAfterAnimation = false;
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
    if (healthy) digitalWrite(OE, LOW);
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
    AutoplayConfig saved{};
    if (preferences.getBytesLength(AUTOPLAY_KEY) == sizeof(saved) &&
        preferences.getBytes(AUTOPLAY_KEY, &saved, sizeof(saved)) == sizeof(saved) &&
        validAutoplay(saved)) {
        autoplay = saved;
        if (autoplay.enabled) startAutoplay();
    }
    StartupConfig savedStartup{};
    if (preferences.getBytesLength(STARTUP_KEY) == sizeof(savedStartup) &&
        preferences.getBytes(STARTUP_KEY, &savedStartup, sizeof(savedStartup)) == sizeof(savedStartup) &&
        validStartup(savedStartup)) {
        startup = savedStartup;
        if (startup.enabled && healthy && allAxesCalibrated() && animationAvailable(startup.code)) {
            autonomous = true;
            startupPending = true;
            waitStarted = millis();
        }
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
        stopServos();
    }
    serviceAutoplay(now);
    if (activeAxis == -1) return;
    if (!autonomous && now - traffic > LEASE_MS) {
        stopServos();
        return;
    }
    if (now - tick < 20) return;
    tick = now;
    uint32_t elapsed = now - animationStarted;
    if (animation == 3) {
        advanceMacro();
        if (activeAxis == -1) return;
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
            return;
        }
    }
    if (releaseAfterAnimation && !animation && axesSettled()) releaseServos();
}
