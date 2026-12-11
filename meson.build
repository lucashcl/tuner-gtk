project('afinador', ['vala', 'c'], version: '0.1.0',
  default_options: ['optimization=2'])

math = meson.get_compiler('c').find_library('m')
gtk = dependency('gtk4', version: '>=4.16')
adwaita = dependency('libadwaita-1', version: '>=1.8')
gstreamer = dependency('gstreamer-1.0')
gst_app = dependency('gstreamer-app-1.0')

executable('afinador',
  'src/main.vala', 'src/audio.vala', 'src/pitch.vala',
  dependencies: [gtk, adwaita, gstreamer, gst_app, math],
  install: true)

pitch_test = executable('pitch-test', 'tests/pitch.vala', 'src/pitch.vala',
  dependencies: [dependency('gobject-2.0'), math])
test('pitch', pitch_test)

install_data('io.github.afinador.Afinador.desktop',
  install_dir: get_option('datadir') / 'applications')
install_data('assets/icon.svg', rename: 'io.github.afinador.Afinador.svg',
  install_dir: get_option('datadir') / 'icons/hicolor/scalable/apps')
install_data('assets/icon-symbolic.svg', rename: 'io.github.afinador.Afinador-symbolic.svg',
  install_dir: get_option('datadir') / 'icons/hicolor/symbolic/apps')
