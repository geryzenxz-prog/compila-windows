#pragma once
#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QWindow>
#include "syncserver.h"
#include <QJsonArray>
#include "src/database/imagerepository.h"
#include "src/database/databasemanager.h"
#include "src/database/eventrepository.h"
#include "src/services/remindermanager.h"

class Database : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList eventos READ eventos NOTIFY eventosChanged)
    Q_PROPERTY(int totalEventos READ totalEventos NOTIFY totalChanged)
    Q_PROPERTY(int cargados READ cargados NOTIFY totalChanged)
    Q_PROPERTY(bool hayMas READ hayMas NOTIFY totalChanged)
    Q_PROPERTY(int tamanoPagina READ tamanoPagina CONSTANT)
    Q_PROPERTY(QStringList diasConNotas READ diasConNotas NOTIFY diasChanged)
    Q_PROPERTY(int imagenesVersion READ imagenesVersion NOTIFY imagenesChanged)
    Q_PROPERTY(QString ultimoError READ ultimoError NOTIFY lastErrorChanged)
    Q_PROPERTY(QString lastError READ lastError NOTIFY lastErrorChanged)
    Q_PROPERTY(QVariantList imagenesPendientes READ imagenesPendientes NOTIFY imagenesPendientesChanged)
    Q_PROPERTY(int recordatoriosVersion READ recordatoriosVersion NOTIFY recordatoriosChanged)
    Q_PROPERTY(QStringList categorias READ categorias NOTIFY categoriasChanged)
    Q_PROPERTY(QVariantMap temasDisponibles READ temasDisponibles NOTIFY temasChanged)
    Q_PROPERTY(bool inicioAutomatico READ inicioAutomatico WRITE setInicioAutomatico NOTIFY inicioAutomaticoChanged)
    Q_PROPERTY(QString rutaSonidoAlerta READ rutaSonidoAlerta CONSTANT)
    Q_PROPERTY(QString rutaIconoApp READ rutaIconoApp CONSTANT)
    Q_PROPERTY(bool syncActivo READ syncActivo NOTIFY syncActivoChanged)
    Q_PROPERTY(QString syncDireccion READ syncDireccion CONSTANT)
    Q_PROPERTY(QString syncIp READ syncIp NOTIFY syncActivoChanged)

public:
    explicit Database(QObject *parent = nullptr);
    ~Database() override;

    QVariantList eventos() const { return m_eventos; }
    int totalEventos() const { return m_total; }
    int cargados() const { return m_eventos.size(); }
    bool hayMas() const { return m_eventos.size() < m_total; }
    int tamanoPagina() const { return kTamanoPagina; }
    QStringList diasConNotas() const { return m_dias; }
    int imagenesVersion() const { return m_imagenesVersion; }
    QString ultimoError() const { return m_lastError; }
    QString lastError() const { return m_lastError; }
    QVariantList imagenesPendientes() const;
    int recordatoriosVersion() const { return m_recordatoriosVersion; }
    QStringList categorias() const { return m_categorias; }
    QVariantMap temasDisponibles() const { return m_temas; }
    bool inicioAutomatico() const;
    void setInicioAutomatico(bool activar);
    QString rutaSonidoAlerta() const;
    QString rutaIconoApp() const;
    bool syncActivo() const;
    QString syncDireccion() const;
    QString syncIp() const;
    Q_INVOKABLE bool iniciarSincronizacion();
    Q_INVOKABLE void detenerSincronizacion();
    int importarNotasSync(const QJsonArray &notas);
    QJsonArray exportarNotasSync(const QStringList &uidsConocidos);
    void importarCategoriasSync(const QJsonArray &categorias);
    QJsonArray exportarCategoriasSync() const;

    Q_INVOKABLE bool abrir();
    Q_INVOKABLE bool initDatabase();
    Q_INVOKABLE void reloadEventos();

    // Carga progresiva: solo se leen de SQLite las notas que se van a mostrar
    Q_INVOKABLE void aplicarFiltro(const QString &categoria, const QString &fecha,
                                   const QString &consulta, bool descendente);
    Q_INVOKABLE void cargarMas();
    Q_INVOKABLE QVariantList paginaEventos(int indice) const;

    Q_INVOKABLE bool agregarEvento(const QString &titulo,
                                   const QString &fecha,
                                   const QString &hora,
                                   const QString &notas,
                                   const QString &categoria,
                                   bool fijada = false);
    Q_INVOKABLE bool actualizarEvento(int id,
                                      const QString &titulo,
                                      const QString &fecha,
                                      const QString &hora,
                                      const QString &notas,
                                      const QString &categoria);
    Q_INVOKABLE bool alternarFijada(int id, bool fijada);
    Q_INVOKABLE bool eliminarEvento(int id);

    Q_INVOKABLE bool agregarCategoria(const QString &nombre);
    Q_INVOKABLE bool eliminarCategoria(const QString &nombre);
    Q_INVOKABLE bool reordenarCategorias(const QStringList &nombres);
    Q_INVOKABLE bool renombrarCategoria(const QString &actual, const QString &nuevo);

    Q_INVOKABLE bool agregarImagenDesdeArchivo(int eventId, const QUrl &url);
    Q_INVOKABLE bool pegarImagenDesdePortapapeles(int eventId);
    Q_INVOKABLE QVariantList imagenesEvento(int eventId);
    Q_INVOKABLE bool eliminarImagen(int imageId);

    Q_INVOKABLE QVariantList recordatoriosEvento(int eventId);
    Q_INVOKABLE bool agregarRecordatorio(int eventId, const QString &fechaHora, const QString &repeticion);
    Q_INVOKABLE bool posponerRecordatorio(int eventId, const QString &titulo, int minutos);
    Q_INVOKABLE bool eliminarRecordatorio(int id);

    Q_INVOKABLE bool agregarImagenPendienteDesdeArchivo(const QUrl &url);
    Q_INVOKABLE bool pegarImagenPendienteDesdePortapapeles();
    Q_INVOKABLE bool eliminarImagenPendiente(int index);
    Q_INVOKABLE void limpiarImagenesPendientes();
    Q_INVOKABLE bool portapapelesContieneImagen() const;

    Q_INVOKABLE void copiarTextoAlPortapapeles(const QString &texto);
    Q_INVOKABLE bool copiarImagenAlPortapapeles(const QUrl &imageUrl);

    Q_INVOKABLE void enfocarVentana(QWindow *win, bool siempreEncima = false);
    Q_INVOKABLE void ponerVentanaEncima(QObject *ventana, bool activar);

    Q_INVOKABLE void recargarTemas();
    Q_INVOKABLE void abrirCarpetaTemas();
    Q_INVOKABLE QUrl importarStickerCorcho(const QUrl &archivo, const QString &filtro = QStringLiteral("ninguno"));
    Q_INVOKABLE QUrl carpetaStickersCorcho() const;
    Q_INVOKABLE bool eliminarStickerCorcho(const QUrl &archivo);
    // Solo el tema Aero admite imagen de fondo. "modo" = "normal" o "compacto".
    Q_INVOKABLE bool guardarFondoTema(const QString &claveTema, const QString &modo, const QUrl &archivo);
    Q_INVOKABLE bool restaurarFondoTema(const QString &claveTema, const QString &modo = QString());
    Q_INVOKABLE QStringList unidades() const;

    Q_INVOKABLE bool exportarZip(const QUrl &destinoUrl, const QString &categoria = QString());
    Q_INVOKABLE bool importarZip(const QUrl &origenUrl);
    Q_INVOKABLE bool exportarPdf(const QUrl &destinoUrl, const QString &categoria = QString());

signals:
    void eventosChanged();          // lista reiniciada o recargada por completo
    void paginaAgregada(int indice); // se añadió una página al final (sin reconstruir las anteriores)
    void totalChanged();
    void diasChanged();
    void imagenesChanged();
    void lastErrorChanged();
    void imagenesPendientesChanged();
    void recordatoriosChanged();
    void categoriasChanged();
    void temasChanged();
    void inicioAutomaticoChanged();
    void recordatorioDisparado(int eventId, const QString &titulo, const QString &cuerpo, bool esPerdida);
    void operacionCompletada(const QString &mensaje);
    void syncActivoChanged();
    void syncMensaje(const QString &mensaje);

private:
    void setError(const QString &err);
    void cargarCategorias();
    void asegurarTemasPorDefecto();
    void asegurarFondosAero();
    void refrescarDias();
    QString carpetaTemas() const;

    DatabaseManager m_databaseManager;
    EventRepository m_eventRepository;
    ImageRepository m_imageRepository;
    ReminderManager m_reminderManager;
    SyncServer m_syncServer;

    static constexpr int kTamanoPagina = 16;
    EventFilter m_filtro;
    QVariantList m_eventos;
    QStringList m_dias;
    int m_total = 0;
    int m_imagenesVersion = 0;
    QString m_lastError;
    int m_recordatoriosVersion = 0;
    QStringList m_categorias;
    QVariantMap m_temas;
};
