#pragma once
#include <QCoreApplication>
#include <QDir>
#include <QString>
#ifdef Q_OS_WIN
#define IMG_DIR "images"
inline QString winData(const QString &s = {}) {
    const QString p = QCoreApplication::applicationDirPath() + "/data" + (s.isEmpty() ? s : "/" + s);
    QDir().mkpath(p); return p;
}
#else
#define IMG_DIR "imagenes"
#endif
