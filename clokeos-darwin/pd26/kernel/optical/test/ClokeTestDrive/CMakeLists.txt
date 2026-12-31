# ClokeOS: only for tests, never in a release. See ClokeTestDrive.cpp
add_kext_bundle(ClokeTestDrive.kext INFO_PLIST Info.plist KERNEL_PRIVATE
    BUNDLE_IDENTIFIER com.clokeos.driver.ClokeTestDrive BUNDLE_VERSION 1.0.0)
set_property(TARGET ClokeTestDrive.kext PROPERTY OUTPUT_NAME ClokeTestDrive)
target_sources(ClokeTestDrive.kext PRIVATE ClokeTestDrive.cpp)
target_include_directories(ClokeTestDrive.kext PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(ClokeTestDrive.kext PRIVATE xnu_kernel_private_headers)
target_compile_options(ClokeTestDrive.kext PRIVATE
    -Wno-sign-conversion -Wno-implicit-int-conversion -Wno-shorten-64-to-32 -Wno-unused-parameter)
set_property(TARGET ClokeTestDrive.kext PROPERTY CXX_STANDARD 17)
install(TARGETS ClokeTestDrive.kext DESTINATION System/Library/Extensions COMPONENT BaseSystem)
