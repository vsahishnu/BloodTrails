// C ABI between Blood (`mac.blood`) and AppKit. Every call runs on the main thread.
#ifndef TRAILS_MAC_H
#define TRAILS_MAC_H
#include <stddef.h>
#include <stdint.h>

// Results larger than an integer are left in a slot: read its length, then copy it out.
enum {
    BT_TEXT = 0,
    BT_RTF = 1,
    BT_HTML = 2,
    BT_PNG = 3,
    BT_FILES = 4,  // newline separated absolute paths
    BT_TYPES = 5,  // newline separated pasteboard type names
    BT_APP = 6,    // frontmost application name
    BT_APP_ID = 7, // frontmost application bundle id
    BT_PIXELS = 8, // straight RGBA
    BT_DIR = 9,    // data directory
    BT_META = 10,  // an imported clip: first copied, last copied, copies, pin; one per line
    BT_RES = 11,   // folder with the art and fonts
    BT_SLOTS = 12,
};

// Actions queued by the menu bar item and read by bt_tray_next (0 when empty).
enum {
    BT_TRAY_OPEN = 1,
    BT_TRAY_PAUSE = 2,
    BT_TRAY_SKIP = 3,
    BT_TRAY_CLEAR = 4,
    BT_TRAY_SETTINGS = 5,
    BT_TRAY_QUIT = 6,
};

uint64_t bt_slot_len(uint64_t slot);
uint64_t bt_slot_copy(uint64_t slot, uint8_t *out, size_t cap);

// 0 ready, 1 another copy is running, -1 the folder is unusable. Fills BT_DIR.
int32_t bt_init(const uint8_t *dir, size_t len);

// Opens a copied web or mail address, or a file, with its usual app. 0 when it can't.
int32_t bt_open(const uint8_t *target, size_t len, uint64_t is_file);

int64_t bt_pb_change_count(void);
// 0 default, 1 ask, 2 always allow, 3 always deny.
int32_t bt_pb_access(void);
// Fills BT_TYPES, BT_APP and BT_APP_ID without reading any content.
int32_t bt_pb_types(void);
// Fills the content slots. Returns 1 when something was read.
int32_t bt_pb_read(void);
void bt_pb_begin(void);
void bt_pb_put(uint64_t slot, const uint8_t *data, size_t len);
// Returns the new change count, or -1.
int64_t bt_pb_commit(void);

// Decode to at most `max` pixels per side into BT_PIXELS. Returns width << 32 | height, 0 on failure.
uint64_t bt_thumb_file(const uint8_t *path, size_t len, uint64_t max);
// Pictures scaled down on other threads. The descriptor from `open` becomes readable when one is ready;
// -1 when there is none. `forget` drops what was asked for and hasn't started.
int32_t bt_thumbs_open(void);
void bt_thumbs_forget(void);
void bt_thumbs_ask(int64_t clip, const uint8_t *path, size_t len, uint64_t max);
// Collects one: its clip or -1, its pixels in BT_PIXELS and its size as bt_thumb_file returns it.
int64_t bt_thumbs_next(void);
uint64_t bt_thumbs_size(void);
uint64_t bt_image_size(const uint8_t *data, size_t len);

int32_t bt_ax_trusted(void);
void bt_ax_prompt(void);
int32_t bt_paste(void);
// 0 Accessibility, 1 clipboard access.
void bt_open_privacy(uint64_t page);
void bt_reveal(const uint8_t *path, size_t len);

// Whether the app opens at login. `set` returns 0 when that could not be changed.
int32_t bt_login_get(void);
int32_t bt_login_set(uint64_t on);

// Returns a file descriptor that becomes readable when an action is queued, or -1.
int32_t bt_tray_open(void);
int32_t bt_tray_next(void);
void bt_tray_state(uint64_t paused, uint64_t skip, const uint8_t *note, size_t len);

// The popup window is larger than its panel, to leave room for what grows out of the frame.
// Moves it so that the panel is 0 centered on the screen, 1 centered under the pointer, 2 where it was.
void bt_place(uint64_t mode, double left, double top, double right, double bottom);
// Moves the popup along with the pointer, from where `first` found the two.
void bt_drag(uint64_t first);
// Splashes blood over a point of the popup, given from its top left, or over the pointer. It has a
// window of its own that takes no input, so the popup can close at once. `level` is 1 to 3.
void bt_splash_load(void);
void bt_splash(double x, double y, uint64_t pointer, uint64_t level);
// For a moment, keeps the second half of a double click from reaching the app behind the popup.
void bt_catch_click(void);
// Fits the glass to the panel.
void bt_inset_glass(double left, double top, double right, double bottom, double radius);

// Opens a copy of Maccy's history. Returns the number of clips, -1 when there is none, -2 when
// macOS or the user said no, -3 when it can't be read. An empty path means Maccy's own.
int64_t bt_maccy_open(const uint8_t *path, size_t len);
// Fills the content slots, BT_TYPES, BT_APP, BT_APP_ID and BT_META with the next clip, oldest first.
// Returns 0 after the last one, and cleans up.
int32_t bt_maccy_next(void);
#endif
