executable(
    app_id,
    'main.vala',
    'Application.vala',
    'DetailPage.vala',
    'FontList.vala',
    'FontService.vala',
    'Library.vala',
    'MainWindow.vala',
    dependencies: [
        core_dep,
        dependency('gtk4', version: '>= 4.14'),
        dependency('granite-9'),
        dependency('marble-9'),
        dependency('cairo'),
        valac.find_library('pangofc', dirs: meson.project_source_root() / 'vapi'),
        meson.get_compiler('c').find_library('pangoft2-1.0')
    ],
    vala_args: ['--pkg', 'pangocairo', '--pkg', 'cairo', '--pkg', 'config', '--vapidir', meson.project_source_root() / 'vapi'],
    c_args: ['-DPKGDATADIR="@0@"'.format(get_option('prefix') / get_option('datadir') / app_id),
             '-DLOCALEDIR="@0@"'.format(get_option('prefix') / get_option('localedir'))],
    install: true
)
