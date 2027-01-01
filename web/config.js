// Settings for the web page. The copy stored on the ESP32 gets its own version from tools/build_esp32.py.
// Everyone who opens the page can read this file, so never put a secret key in it.
window.GENU_CONFIG = {
  name: 'Darshan',
  device: 'http://192.168.4.1',   // the ESP32's address on its own Wi-Fi
  onDevice: false,                // true when the ESP32 itself serves this page
  ai: { url: '', key: '' },       // optional: address and publishable key of the ai-recommend function. Needs internet.
};
