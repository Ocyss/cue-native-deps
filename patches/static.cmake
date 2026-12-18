# The sources have already been checked out at the locked commits.
include(${PROJECT_SOURCE_DIR}/cmake/packages_check.cmake)
foreach(package IN LISTS CUE_PACKAGES)
    set(SOURCE_LOCATION "${SINGLE_SOURCE_LOCATION}/${package}")
    include("${CMAKE_CURRENT_SOURCE_DIR}/${package}.cmake")
endforeach()
add_custom_target(cue-static DEPENDS ${CUE_PACKAGES})
