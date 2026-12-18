// Runs Noctalia's own chord parser and matcher (lib/core/input/key_chord.cpp, compiled as is)
// on the chords a plugin declares, then reports which declared chord receives each key event
// Wayland would deliver. Built and run by run.sh.
#include "core/input/key_chord.h"
#include "core/input/key_modifiers.h"
#include <xkbcommon/xkbcommon-keysyms.h>
#include <xkbcommon/xkbcommon.h>
#include <cstdio>
#include <string>
#include <vector>

int main(int argc, char** argv) {
  // The chords to check come from the command line (run.sh passes the plugin's capture_keys).
  std::vector<std::string> specs(argv + 1, argv + argc);
  struct Event { const char* label; std::uint32_t sym; std::uint32_t mods; };
  const std::vector<Event> events = {
      {"Space", XKB_KEY_space, 0}, {"R", XKB_KEY_r, 0},
      {"Up", XKB_KEY_Up, 0}, {"Down", XKB_KEY_Down, 0}, {"Left", XKB_KEY_Left, 0}, {"Right", XKB_KEY_Right, 0},
      {"Tab", XKB_KEY_Tab, 0},
      {"Shift+Tab (ISO_Left_Tab, Shift)", XKB_KEY_ISO_Left_Tab, KeyMod::Shift},
      {"Shift+Tab (Tab, Shift)", XKB_KEY_Tab, KeyMod::Shift},
      {"Ctrl+Tab", XKB_KEY_Tab, KeyMod::Ctrl},
      {"Ctrl+Shift+Tab (ISO_Left_Tab, Ctrl+Shift)", XKB_KEY_ISO_Left_Tab, KeyMod::Ctrl | KeyMod::Shift},
      {"PageUp", XKB_KEY_Page_Up, 0}, {"PageDown", XKB_KEY_Page_Down, 0},
      {"Home", XKB_KEY_Home, 0}, {"End", XKB_KEY_End, 0},
      {"Return", XKB_KEY_Return, 0}, {"KP_Enter", XKB_KEY_KP_Enter, 0}, {"Delete", XKB_KEY_Delete, 0},
  };
  std::vector<std::pair<std::string, KeyChord>> parsed;
  std::printf("== parsing\n");
  for (const auto& s : specs) {
    try {
      auto c = parseKeyChordSpec(s, false);
      if (!c) { std::printf("  %-26s REJECTED by the parser\n", s.c_str()); continue; }
      std::printf("  %-26s ok  -> %s\n", s.c_str(), keyChordToString(*c).c_str());
      parsed.emplace_back(s, *c);
    } catch (const std::exception& e) { std::printf("  %-26s throws: %s\n", s.c_str(), e.what()); }
  }
  std::printf("== which declared chord receives each key event\n");
  for (const auto& e : events) {
    std::string hits;
    for (const auto& [spec, chord] : parsed) if (keyChordMatches(chord, e.sym, e.mods)) hits += "\"" + spec + "\" ";
    std::printf("  %-42s -> %s\n", e.label, hits.empty() ? "(nothing: key goes to the host)" : hits.c_str());
  }
}
