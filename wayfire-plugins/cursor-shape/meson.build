wayfire_dep = dependency('wayfire',       version: '>=0.10', required: true)
wlroots_dep = dependency('wlroots-0.19',                       required: true)

plugindir = wayfire_dep.get_variable(
  pkgconfig: 'plugindir',
  default_value: get_option('libdir') / 'wayfire',
)
metadatadir = wayfire_dep.get_variable(
  pkgconfig: 'metadatadir',
  default_value: get_option('datadir') / 'wayfire' / 'metadata',
)

# wlr_cursor_shape_v1.h includes this protocol header, which wlroots doesn't install.
cursor_shape_header = custom_target(
  'cursor-shape-v1-protocol.h',
  input:   dependency('wayland-protocols').get_variable('pkgdatadir') / 'staging/cursor-shape/cursor-shape-v1.xml',
  output:  'cursor-shape-v1-protocol.h',
  command: [find_program(dependency('wayland-scanner', native: true).get_variable('wayland_scanner')),
            'server-header', '@INPUT@', '@OUTPUT@'],
)

shared_module(
  'wayfire-cursor-shape',
  'src/cursor-shape.cpp', cursor_shape_header,
  dependencies: [wayfire_dep, wlroots_dep],
  cpp_args:     ['-std=c++17', '-DWLR_USE_UNSTABLE'],
  name_prefix:  'lib',
  install:      true,
  install_dir:  plugindir,
)

install_data(
  'metadata/wayfire-cursor-shape.xml',
  install_dir: metadatadir,
)
