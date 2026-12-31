# ClokeOS: optical drives (CD, DVD, HD DVD, Blu-ray) on any connection that takes a ClokeSCSICommand
add_kext_bundle(ClokeOptical.kext INFO_PLIST Info.plist KERNEL_PRIVATE
    BUNDLE_IDENTIFIER com.clokeos.driver.ClokeOptical BUNDLE_VERSION 1.0.0)
set_property(TARGET ClokeOptical.kext PROPERTY OUTPUT_NAME ClokeOptical)
target_sources(ClokeOptical.kext PRIVATE ClokeOpticalDrive.cpp)
target_include_directories(ClokeOptical.kext PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/../IOBDStorageFamily/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../IODVDStorageFamily/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../IOCDStorageFamily/include
    ${CMAKE_CURRENT_SOURCE_DIR}/../IOStorageFamily/include)
target_link_libraries(ClokeOptical.kext PRIVATE xnu_kernel_private_headers IOStorageFamilyHeaders)
add_dependencies(ClokeOptical.kext IOBDStorageFamily.kext)
target_compile_options(ClokeOptical.kext PRIVATE
    -Wno-sign-conversion -Wno-implicit-int-conversion -Wno-shorten-64-to-32
    -Wno-deprecated-declarations -Wno-unused-variable -Wno-inconsistent-missing-override)
set_property(TARGET ClokeOptical.kext PROPERTY CXX_STANDARD 17)
install(TARGETS ClokeOptical.kext DESTINATION System/Library/Extensions COMPONENT BaseSystem)
