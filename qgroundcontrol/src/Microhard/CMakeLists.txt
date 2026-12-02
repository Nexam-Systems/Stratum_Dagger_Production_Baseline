# ============================================================================
# Microhard Module
# STRATUM KAN-54: Microhard radio link-quality monitor. Polls the ground and
# air radios over Telnet (AT+MWSTATUS) for uplink/downlink SNR shown on the
# top status bar.
# ============================================================================

target_sources(${CMAKE_PROJECT_NAME}
    PRIVATE
        MicrohardLinkMonitor.cc
        MicrohardLinkMonitor.h
)

target_include_directories(${CMAKE_PROJECT_NAME} PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
