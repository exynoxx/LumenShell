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

shared_module(
  'wayfire-fly-peek',
  'src/fly-peek.cpp',
  dependencies: [wayfire_dep, wlroots_dep],
  include_directories: include_directories('../common'),
  cpp_args:     ['-std=c++17'],
  name_prefix:  'lib',
  install:      true,
  install_dir:  plugindir,
)

install_data(
  'metadata/wayfire-fly-peek.xml',
  install_dir: metadatadir,
)

test('fly-paths', executable('test-fly-paths', '../../tests/fly_paths.cpp',
  cpp_args: ['-std=c++17'], build_by_default: false))
