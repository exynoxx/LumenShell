# Replaces upstream's: installs to Wayfire's own plugin dir under any prefix and
# skips the translations (they need gettext).
project('pixdecor', 'cpp', license: 'MIT')

wayfire_dep = dependency('wayfire', version: '>=0.10', required: true)

plugindir = wayfire_dep.get_variable(
  pkgconfig: 'plugindir',
  default_value: get_option('libdir') / 'wayfire',
)
metadatadir = wayfire_dep.get_variable(
  pkgconfig: 'metadatadir',
  default_value: get_option('datadir') / 'wayfire' / 'metadata',
)

shared_module(
  'pixdecor',
  files('src/decoration.cpp', 'src/deco-subsurface.cpp', 'src/deco-button.cpp',
        'src/deco-layout.cpp', 'src/deco-theme.cpp', 'src/deco-effects.cpp'),
  dependencies: [wayfire_dep],
  cpp_args:     ['-std=c++17', '-DWLR_USE_UNSTABLE', '-DWAYFIRE_PLUGIN'],
  link_args:    ['-rdynamic'],
  name_prefix:  'lib',
  install:      true,
  install_dir:  plugindir,
)

install_data('metadata/pixdecor.xml', install_dir: metadatadir)
