cmake_minimum_required(VERSION 3.21)
project(MiAgendaDigital VERSION 0.2 LANGUAGES CXX)

if(WIN32)
    enable_language(RC)
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Qt publico solamente. No se requiere GuiPrivate para compilar Windows.
find_package(Qt6 6.6 REQUIRED COMPONENTS
    Quick QuickControls2 Sql Widgets PrintSupport Multimedia Network
)
qt_standard_project_setup(REQUIRES 6.6)

qt_add_executable(appMiAgendaDigital
    main.cpp
)

qt_add_qml_module(appMiAgendaDigital
    URI MiAgendaDigital
    VERSION 1.0
    QML_FILES
        Main.qml
        FondoAero.qml
        FondoAeroEfecto.qml
    SOURCES
        database.h
        database.cpp
        syncserver.h
        syncserver.cpp
        win.h
        src/models/event.h
        src/models/event.cpp
        src/database/databasemanager.h
        src/database/databasemanager.cpp
        src/database/eventrepository.h
        src/database/eventrepository.cpp
        src/database/imagerepository.h
        src/database/imagerepository.cpp
        src/services/notificationservice.h
        src/services/notificationservice.cpp
        src/services/remindermanager.h
        src/services/remindermanager.cpp
)

target_link_libraries(appMiAgendaDigital PRIVATE
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::Sql
    Qt6::Widgets
    Qt6::PrintSupport
    Qt6::Multimedia
    Qt6::Network
)

# Se usa el ZIP nativo portable; no se enlazan módulos privados de Qt.

if(MSVC)
    target_compile_options(appMiAgendaDigital PRIVATE /utf-8)
endif()

if(WIN32)
    # windres (MinGW) resuelve "app.ico" respecto al directorio de trabajo, no al
    # del .rc; copiar ambos juntos al directorio de compilación funciona igual
    # con MSVC (rc.exe) y con MinGW (windres).
    configure_file(recursos/app.ico ${CMAKE_CURRENT_BINARY_DIR}/rc/app.ico COPYONLY)
    configure_file(recursos/app.rc  ${CMAKE_CURRENT_BINARY_DIR}/rc/app.rc  COPYONLY)
    target_sources(appMiAgendaDigital PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/rc/app.rc)
    target_include_directories(appMiAgendaDigital PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/rc)
    set_target_properties(appMiAgendaDigital PROPERTIES WIN32_EXECUTABLE TRUE)
    target_link_libraries(appMiAgendaDigital PRIVATE shell32)
endif()

qt_add_resources(appMiAgendaDigital "icono"
    PREFIX "/"
    BASE "."
    FILES icono.png
)

qt_add_resources(appMiAgendaDigital "aero"
    PREFIX "/aero"
    BASE "aero"
    FILES
        aero/aero-normal.jpg
        aero/aero-compacto.jpg
)

# El código XCB y DBus solo se compila en Linux; Windows no depende de ellos.
if(UNIX AND NOT APPLE AND NOT ANDROID)
    find_package(Qt6 REQUIRED COMPONENTS DBus)
    target_link_libraries(appMiAgendaDigital PRIVATE Qt6::DBus)
    target_compile_definitions(appMiAgendaDigital PRIVATE MIAGENDA_HAS_DBUS)
    target_sources(appMiAgendaDigital PRIVATE skiptaskbar.cpp skiptaskbar.h skiptaskbar_xcb.h)
    target_link_libraries(appMiAgendaDigital PRIVATE xcb)
    target_compile_definitions(appMiAgendaDigital PRIVATE MIAGENDA_HAS_XCB)
endif()

include(GNUInstallDirs)
install(TARGETS appMiAgendaDigital
    BUNDLE DESTINATION .
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)
install(FILES alerta.wav icono.png DESTINATION ${CMAKE_INSTALL_BINDIR})
