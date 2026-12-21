core_test = executable('core-test', 'CoreTest.vala', dependencies: core_dep)
test('core', core_test, timeout: 300)

test('data', find_program('python3'), args: ['-I', files('check-data.py'), meson.project_source_root()])
