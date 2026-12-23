#include <QApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QSystemTrayIcon>
#include <QMenu>
#include <QAction>
#include <QIcon>
#include <QWindow>
#include <QDebug>
#include <QDir>
#include <QColor>
#include <QPixmap>
#include <QSettings>
#include <QSysInfo>
#include <QFile>
#include <QTextStream>
#include <QDateTime>
#include <QCryptographicHash>
#include <QInputDialog>
#include <QLineEdit>
#include <QDialog>
#include <QVBoxLayout>
#include <QHBoxLayout>
#include <QLabel>
#include <QMessageBox>
#include <QRandomGenerator>
#include <QPushButton>
#include "database.h"
#include "win.h"
#ifndef Q_OS_WIN
#include "skiptaskbar.h"
#endif

#ifdef Q_OS_WIN
// Como el .exe no tiene consola, los errores se guardan en data/log/arranque.log
// (junto al ejecutable) para saber por qué se cerró la app si vuelve a pasar.
static void escribirLog(QtMsgType, const QMessageLogContext &, const QString &msg)
{
    QFile f(winData("log") + "/arranque.log");
    if (f.open(QIODevice::Append | QIODevice::Text))
        QTextStream(&f) << QDateTime::currentDateTime().toString("yyyy-MM-dd HH:mm:ss ") << msg << "\n";
}
#endif

#ifdef Q_OS_WIN
class WindowsSecurityController final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool loginEnabled READ loginEnabled NOTIFY loginEnabledChanged)
    Q_PROPERTY(QString securityMode READ securityMode NOTIFY securityModeChanged)
public:
    explicit WindowsSecurityController(QObject *parent = nullptr) : QObject(parent)
    {
        actualizarModoSeguridad();
    }

    bool loginEnabled() const { return settings().value(QStringLiteral("Seguridad/loginEnabled"), false).toBool(); }
    QString securityMode() const { return m_securityMode; }

    bool prepararInicio()
    {
        actualizarModoSeguridad();
        return true;
    }

    Q_INVOKABLE bool continuarSinClave()
    {
        QSettings cfg = settings();
        cfg.setValue(QStringLiteral("Seguridad/decisionTomada"), true);
        cfg.setValue(QStringLiteral("Seguridad/loginEnabled"), false);
        cfg.remove(QStringLiteral("Seguridad/salt"));
        cfg.remove(QStringLiteral("Seguridad/passwordHash"));
        cfg.sync();
        if (cfg.status() != QSettings::NoError) return false;
        actualizarModoSeguridad();
        emit loginEnabledChanged();
        return true;
    }

    Q_INVOKABLE bool crearClaveDesdeQml(const QString &nueva, const QString &confirmacion)
    {
        if (nueva.size() < 8) return false;
        if (nueva != confirmacion) return false;
        if (!guardarClave(nueva)) return false;
        QSettings cfg = settings();
        cfg.setValue(QStringLiteral("Seguridad/decisionTomada"), true);
        cfg.setValue(QStringLiteral("Seguridad/loginEnabled"), true);
        cfg.sync();
        if (cfg.status() != QSettings::NoError) return false;
        m_securityMode = QStringLiteral("none");
        emit securityModeChanged();
        emit loginEnabledChanged();
        return true;
    }

    Q_INVOKABLE bool iniciarSesion(const QString &password)
    {
        if (!verificar(password)) return false;
        m_securityMode = QStringLiteral("none");
        emit securityModeChanged();
        return true;
    }

    Q_INVOKABLE void configurarLogin()
    {
        m_securityMode = loginEnabled() ? QStringLiteral("disable") : QStringLiteral("enable");
        emit securityModeChanged();
    }

    Q_INVOKABLE bool desactivarInicioSesion(const QString &password)
    {
        if (!verificar(password)) return false;
        QSettings cfg = settings();
        cfg.setValue(QStringLiteral("Seguridad/loginEnabled"), false);
        cfg.remove(QStringLiteral("Seguridad/salt"));
        cfg.remove(QStringLiteral("Seguridad/passwordHash"));
        cfg.sync();
        if (cfg.status() != QSettings::NoError) return false;
        m_securityMode = QStringLiteral("none");
        emit securityModeChanged();
        emit loginEnabledChanged();
        return true;
    }

    Q_INVOKABLE bool activarInicioSesion(const QString &nueva, const QString &confirmacion)
    {
        if (nueva.size() < 8 || nueva != confirmacion) return false;
        if (!guardarClave(nueva)) return false;
        QSettings cfg = settings();
        cfg.setValue(QStringLiteral("Seguridad/decisionTomada"), true);
        cfg.setValue(QStringLiteral("Seguridad/loginEnabled"), true);
        cfg.sync();
        if (cfg.status() != QSettings::NoError) return false;
        m_securityMode = QStringLiteral("none");
        emit securityModeChanged();
        emit loginEnabledChanged();
        return true;
    }

signals:
    void loginEnabledChanged();
    void securityModeChanged();

private:
    QString m_securityMode = QStringLiteral("setup");

    void actualizarModoSeguridad()
    {
        QSettings cfg = settings();
        const QString anterior = m_securityMode;
        if (!cfg.value(QStringLiteral("Seguridad/decisionTomada"), false).toBool()) {
            m_securityMode = QStringLiteral("setup");
        } else if (loginEnabled()) {
            m_securityMode = QStringLiteral("login");
        } else {
            m_securityMode = QStringLiteral("none");
        }
        if (anterior != m_securityMode) emit securityModeChanged();
    }

    static QSettings settings() { return QSettings(); }

    static QString solicitarContrasena(const QString &mensaje, bool *ok)
    {
        QDialog dialog;
        dialog.setWindowTitle(QStringLiteral("Mi Agenda Digital"));
        dialog.setWindowFlags(Qt::Dialog | Qt::FramelessWindowHint);
        dialog.setModal(true);
        dialog.setFixedWidth(400);
        dialog.setStyleSheet(QStringLiteral(
            "QDialog { background: #111827; color: #f3f4f6; }"
            "QLabel { color: #e5e7eb; }"
            "QLineEdit { background: #1f2937; color: #f9fafb; border: 1px solid #4b5563;"
            " border-radius: 6px; padding: 10px; selection-background-color: #2563eb; }"
            "QPushButton { background: #374151; color: #f9fafb; border: 0; border-radius: 6px;"
            " padding: 8px 18px; }"
            "QPushButton:hover { background: #4b5563; }"
            "QPushButton#acceptButton { background: #2563eb; }"
            "QPushButton#acceptButton:hover { background: #1d4ed8; }"));

        auto *layout = new QVBoxLayout(&dialog);
        layout->setContentsMargins(24, 22, 24, 18);
        layout->setSpacing(14);

        auto *prompt = new QLabel(mensaje, &dialog);
        prompt->setWordWrap(true);
        layout->addWidget(prompt);

        auto *password = new QLineEdit(&dialog);
        password->setEchoMode(QLineEdit::Password);
        password->setPlaceholderText(QStringLiteral("Contraseña"));
        layout->addWidget(password);

        auto *buttons = new QHBoxLayout();
        buttons->addStretch();
        auto *cancelButton = new QPushButton(QStringLiteral("Cancelar"), &dialog);
        auto *acceptButton = new QPushButton(QStringLiteral("Aceptar"), &dialog);
        acceptButton->setObjectName(QStringLiteral("acceptButton"));
        acceptButton->setDefault(true);
        buttons->addWidget(cancelButton);
        buttons->addWidget(acceptButton);
        layout->addLayout(buttons);

        auto *brand = new QLabel(QStringLiteral("Mi Agenda Digital"), &dialog);
        brand->setAlignment(Qt::AlignHCenter);
        brand->setStyleSheet(QStringLiteral("color: #9ca3af; font-size: 13px;"));
        layout->addWidget(brand);

        auto *signature = new QLabel(QStringLiteral("by GerDark"), &dialog);
        signature->setAlignment(Qt::AlignRight);
        signature->setStyleSheet(QStringLiteral("color: #6b7280; font-size: 11px;"));
        layout->addWidget(signature);

        QObject::connect(cancelButton, &QPushButton::clicked, &dialog, &QDialog::reject);
        QObject::connect(acceptButton, &QPushButton::clicked, &dialog, &QDialog::accept);
        QObject::connect(password, &QLineEdit::returnPressed, acceptButton, &QPushButton::click);

        *ok = dialog.exec() == QDialog::Accepted;
        return *ok ? password->text() : QString();
    }

    static QByteArray hmacSha256(const QByteArray &key, const QByteArray &message)
    {
        QByteArray k = key;
        if (k.size() > 64) k = QCryptographicHash::hash(k, QCryptographicHash::Sha256);
        k = k.leftJustified(64, char(0), true);
        QByteArray inner(64, char(0x36)), outer(64, char(0x5c));
        for (qsizetype i = 0; i < 64; ++i) {
            inner[i] = char(quint8(inner[i]) ^ quint8(k[i]));
            outer[i] = char(quint8(outer[i]) ^ quint8(k[i]));
        }
        return QCryptographicHash::hash(outer + QCryptographicHash::hash(inner + message, QCryptographicHash::Sha256), QCryptographicHash::Sha256);
    }

    static QByteArray derivar(const QString &password, const QByteArray &salt)
    {
        constexpr int rounds = 120000;
        const QByteArray pass = password.toUtf8();
        QByteArray u = hmacSha256(pass, salt + QByteArray::fromHex("00000001"));
        QByteArray t = u;
        for (int round = 1; round < rounds; ++round) {
            u = hmacSha256(pass, u);
            for (qsizetype i = 0; i < t.size(); ++i) t[i] = char(quint8(t[i]) ^ quint8(u[i]));
        }
        return t;
    }

    bool crearNuevaClave()
    {
        bool ok = false;
        const QString nueva = QInputDialog::getText(nullptr, QStringLiteral("Crear contraseña"),
            QStringLiteral("Crea una contraseña nueva (mínimo 8 caracteres):"), QLineEdit::Password, QString(), &ok);
        if (!ok) return false;
        if (nueva.size() < 8) {
            QMessageBox::warning(nullptr, QStringLiteral("Contraseña demasiado corta"), QStringLiteral("Usa al menos 8 caracteres."));
            return false;
        }
        const QString confirmar = QInputDialog::getText(nullptr, QStringLiteral("Confirmar contraseña"),
            QStringLiteral("Vuelve a escribir la contraseña:"), QLineEdit::Password, QString(), &ok);
        if (!ok || nueva != confirmar) {
            QMessageBox::warning(nullptr, QStringLiteral("Contraseña no válida"), QStringLiteral("Las contraseñas no coinciden."));
            return false;
        }
        return guardarClave(nueva);
    }

    bool guardarClave(const QString &nueva)
    {
        QByteArray salt;
        for (int i = 0; i < 4; ++i) {
            const quint32 r = QRandomGenerator::system()->generate();
            salt.append(reinterpret_cast<const char *>(&r), sizeof(r));
        }
        QSettings cfg = settings();
        cfg.setValue(QStringLiteral("Seguridad/salt"), QString::fromLatin1(salt.toBase64()));
        cfg.setValue(QStringLiteral("Seguridad/passwordHash"), QString::fromLatin1(derivar(nueva, salt).toBase64()));
        cfg.sync();
        return cfg.status() == QSettings::NoError;
    }

    bool verificar(const QString &password) const
    {
        const QSettings cfg = settings();
        const QByteArray salt = QByteArray::fromBase64(cfg.value(QStringLiteral("Seguridad/salt")).toString().toLatin1());
        const QByteArray esperado = QByteArray::fromBase64(cfg.value(QStringLiteral("Seguridad/passwordHash")).toString().toLatin1());
        if (salt.size() != 16 || esperado.size() != 32) return false;
        const QByteArray actual = derivar(password, salt);
        quint8 diferencia = 0;
        for (qsizetype i = 0; i < esperado.size(); ++i) diferencia |= quint8(actual[i]) ^ quint8(esperado[i]);
        return diferencia == 0;
    }
};
#endif

int main(int argc, char *argv[])
{
    // Estilo "Basic": respeta por completo la paleta del tema (botones, textos, menús, diálogos)
    // y no usa el estilo del escritorio (KDE/Windows), que ignoraba los colores del tema.
    if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE"))
        qputenv("QT_QUICK_CONTROLS_STYLE", "Basic");

    // KDE/Wayland no permite «siempre encima» ni fijar la posición:
    // se usa XWayland (xcb) salvo que el usuario elija otra plataforma.
    if (!QSysInfo::productType().startsWith("windows") && qEnvironmentVariableIsEmpty("QT_QPA_PLATFORM"))
        qputenv("QT_QPA_PLATFORM", "xcb;wayland");

    QApplication app(argc, argv);
#ifndef Q_OS_WIN
    SkipTaskbar::install(&app);
#endif   // sin icono en la barra de tareas
    QApplication::setOrganizationName("MiAgendaDigital");
    QApplication::setApplicationName("MiAgendaDigital");
    QApplication::setQuitOnLastWindowClosed(false);

#ifdef Q_OS_WIN
    qInstallMessageHandler(escribirLog);
    qInfo() << "Inicio de sesión opcional de Windows inicializado.";
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, winData("config"));
    WindowsSecurityController securityController;
    if (!securityController.prepararInicio()) return 1;
    // La caché de QML se guarda junto al .exe (nada en AppData).
    if (qEnvironmentVariableIsEmpty("QML_DISK_CACHE_PATH"))
        qputenv("QML_DISK_CACHE_PATH", winData("cache").toLocal8Bit());
#endif
    Database database;
    if (!database.abrir()) {
        qCritical() << "No se pudo iniciar la base de datos:" << database.ultimoError();
        return -1;
    }

    QIcon appIcon(database.rutaIconoApp());
    app.setWindowIcon(appIcon);

    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty("database", &database);
#ifdef Q_OS_WIN
    engine.rootContext()->setContextProperty("securityController", &securityController);
#endif

    bool startMinimized = false;
    for (int i = 1; i < argc; ++i) {
        if (QString::fromLocal8Bit(argv[i]) == QStringLiteral("--minimized")) {
            startMinimized = true;
        }
    }
    engine.rootContext()->setContextProperty("iniciarMinimizado", startMinimized);

    QObject::connect(
        &engine,
        &QQmlApplicationEngine::objectCreationFailed,
        &app,
        []() { QCoreApplication::exit(-1); },
        Qt::QueuedConnection
    );

    engine.loadFromModule("MiAgendaDigital", "Main");
#ifdef Q_OS_WIN
    qInfo() << "Agenda cargada. Ventanas:" << engine.rootObjects().size();
    // Recién ahora (la agenda ya existe) se activa el cierre al cerrar la última ventana.
    QApplication::setQuitOnLastWindowClosed(true);
    if (startMinimized && securityController.securityMode() == QStringLiteral("none")
        && !engine.rootObjects().isEmpty())
        if (auto *w = qobject_cast<QWindow *>(engine.rootObjects().first())) w->showMinimized();
#endif

    QSystemTrayIcon *trayIcon = nullptr;
    if (!QSysInfo::productType().startsWith("windows") && QSystemTrayIcon::isSystemTrayAvailable()) {
        if (appIcon.isNull()) { appIcon = QIcon::fromTheme(QStringLiteral("office-calendar"), QIcon(QStringLiteral(":/qt/qml/MiAgendaDigital/icon.png"))); }
        if (appIcon.isNull()) { QPixmap pm(32, 32); pm.fill(QColor("#3b82f6")); appIcon = QIcon(pm); }
        trayIcon = new QSystemTrayIcon(appIcon, &app);
        trayIcon->setToolTip(QStringLiteral("Mi Agenda Digital"));

        QMenu *trayMenu = new QMenu();
        QAction *abrirAction = trayMenu->addAction(QStringLiteral("Abrir Agenda"));
        trayMenu->addSeparator();
        QAction *salirAction = trayMenu->addAction(QStringLiteral("Salir"));

        auto mostrarVentana = [&engine]() {
            if (engine.rootObjects().isEmpty()) return;
            QWindow *win = qobject_cast<QWindow *>(engine.rootObjects().first());
            if (win) {
                win->show();
                win->raise();
                win->requestActivate();
            }
        };

        QObject::connect(abrirAction, &QAction::triggered, &app, mostrarVentana);
        QObject::connect(salirAction, &QAction::triggered, &app, &QCoreApplication::quit);
        QObject::connect(trayIcon, &QSystemTrayIcon::activated, &app, [mostrarVentana](QSystemTrayIcon::ActivationReason reason) {
            if (reason == QSystemTrayIcon::Trigger || reason == QSystemTrayIcon::DoubleClick) {
                mostrarVentana();
            }
        });

        trayIcon->setContextMenu(trayMenu);
        trayIcon->show();
    }

    const int rc = app.exec();
#ifdef Q_OS_WIN
    qInfo() << "Fin. Codigo de salida:" << rc;
#endif
    return rc;
}

#ifdef Q_OS_WIN
#include "main.moc"
#endif
