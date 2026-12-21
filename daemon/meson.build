libexecdir = get_option('prefix') / get_option('libexecdir')
datadir = get_option('datadir')
prefix_lib = get_option('prefix') / 'lib'

daemon = executable(
    'oculus-fontsd',
    'Main.vala',
    'Service.vala',
    meson.project_source_root() / 'src' / 'core' / 'FontFile.vala',
    dependencies: font_deps + [dependency('polkit-gobject-1')],
    install: true,
    install_dir: libexecdir
)

unit = configuration_data()
unit.set('libexecdir', libexecdir)
configure_file(input: 'oculus-fontsd.service.in', output: 'oculus-fontsd.service', configuration: unit,
               install_dir: prefix_lib / 'systemd' / 'system')
install_data('com.oculusdesktop.Fonts1.service', install_dir: datadir / 'dbus-1' / 'system-services')
install_data('com.oculusdesktop.Fonts1.conf', install_dir: datadir / 'dbus-1' / 'system.d')
install_data('com.oculusdesktop.fonts.policy', install_dir: datadir / 'polkit-1' / 'actions')
install_data('oculus-fonts.sysusers', rename: 'oculus-fonts.conf', install_dir: prefix_lib / 'sysusers.d')
install_data('oculus-fonts.tmpfiles', rename: 'oculus-fonts.conf', install_dir: prefix_lib / 'tmpfiles.d')

daemon_test = executable('daemon-test', 'DaemonTest.vala', dependencies: font_deps)
test('daemon', daemon_test, args: [daemon, meson.current_source_dir()], depends: daemon, timeout: 120)
