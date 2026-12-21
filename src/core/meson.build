font_files = files('FontFile.vala')

core_deps = font_deps + [
    dependency('json-glib-1.0'),
    dependency('libarchive'),
    dependency('libsoup-3.0')
]

core = static_library(
    'fonts-core',
    font_files,
    'Catalog.vala',
    'Fetcher.vala',
    'Inventory.vala',
    'UserStore.vala',
    dependencies: core_deps
)

core_dep = declare_dependency(
    link_with: core,
    include_directories: include_directories('.'),
    dependencies: core_deps
)
