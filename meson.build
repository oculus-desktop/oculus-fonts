project(
    'com.oculusdesktop.fonts',
    'vala', 'c',
    version: '27.0',
    license: 'GPL-3.0-or-later',
    meson_version: '>= 1.1'
)

app_id = meson.project_name()

i18n = import('i18n')
gnome = import('gnome')
cc = meson.get_compiler('c')
valac = meson.get_compiler('vala')

add_project_arguments(
    '-D_GNU_SOURCE',
    '-DGETTEXT_PACKAGE="@0@"'.format(app_id),
    '-DG_LOG_DOMAIN="fonts"',
    language: 'c'
)

# fontconfig and FreeType's headers for C only: our own vapi, not a Vala package
fontconfig = declare_dependency(
    compile_args: '-I' + dependency('freetype2').get_variable(pkgconfig: 'includedir') / 'freetype2',
    dependencies: cc.find_library('fontconfig')
)

# What the service needs too: reading font files, nothing graphical
font_deps = [
    dependency('glib-2.0', version: '>= 2.80'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('gio-unix-2.0'),
    fontconfig,
    valac.find_library('posix'),
    valac.find_library('fontscan', dirs: meson.current_source_dir() / 'vapi')
]

if get_option('daemon')
    subdir('daemon')
endif

if get_option('app')
    subdir('src/core')
    subdir('tests')
    subdir('data')
    subdir('src')
    subdir('po')

    # The window itself, built from the app's sources; exits 77 without a display. Declared here rather than in tests/:
        # valac only takes sources from below the folder that builds them
    ui_test = executable(
        'ui-test',
        'tests/UiTest.vala',
        files(
            'src/Application.vala',
            'src/DetailPage.vala',
            'src/FontList.vala',
            'src/FontService.vala',
            'src/Library.vala',
            'src/MainWindow.vala'
        ),
        dependencies: [
            core_dep,
            dependency('gtk4', version: '>= 4.14'),
            dependency('granite-9'),
            dependency('marble-9'),
            dependency('cairo'),
            valac.find_library('pangofc', dirs: meson.project_source_root() / 'vapi'),
            cc.find_library('pangoft2-1.0')
        ],
        vala_args: ['--pkg', 'pangocairo', '--pkg', 'cairo', '--pkg', 'config',
                    '--vapidir', meson.project_source_root() / 'vapi'],
        # No shipped catalog and no translations: the test writes its own
        c_args: ['-DPKGDATADIR="/nonexistent"', '-DLOCALEDIR="/nonexistent"'],
        build_by_default: false
    )
    test('ui', ui_test, timeout: 300)

    gnome.post_install(gtk_update_icon_cache: true, update_desktop_database: true)
endif
