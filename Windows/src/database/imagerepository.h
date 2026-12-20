#pragma once

#include <QImage>
#include <QList>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QVariantList>

class DatabaseManager;

class ImageRepository
{
public:
    explicit ImageRepository(DatabaseManager *manager);

    // Imágenes de notas ya existentes
    bool addFromFile(int eventId, const QUrl &sourceUrl);
    bool addFromClipboard(int eventId);
    bool addFromDataUrl(int eventId, const QString &dataUrl);
    QVariantList fetchForEvent(int eventId);

    // Quita una imagen de la nota y borra su archivo del disco
    bool removeImage(int imageId);
    bool removeAllForEvent(int eventId);

    // Imágenes provisionales para una nota nueva
    bool addDraftFromFile(const QUrl &sourceUrl);
    bool addDraftFromClipboard();
    QVariantList pendingImages() const;
    bool removePendingImage(int index);
    void clearPendingImages();
    bool clipboardHasImage() const;

    // Guardado y recuperación de imágenes provisionales
    bool saveDraftForEvent(int eventId);
    void rollbackDraftFiles();
    void confirmDraftSaved();

    QString lastError() const;

private:
    bool saveImage(
        int eventId,
        const QImage &image,
        QString *savedPath = nullptr
    );

    // Copia el archivo original byte a byte: conserva calidad, tamaño y formato
    bool saveFileCopy(int eventId, const QString &sourcePath, QString *savedPath = nullptr);

    QString imagesDirectory() const;
    void setError(const QString &error);

    DatabaseManager *m_manager;

    QString m_lastError;

    // Una imagen pendiente es o un archivo del disco (se copia tal cual, sin
    // recomprimir ni cargarlo entero en memoria) o una imagen del portapapeles.
    struct PendingImage {
        QString path;
        QImage image;
    };
    QList<PendingImage> m_pendingImages;
    QStringList m_pendingThumbs;   // miniaturas ya codificadas (se calculan una sola vez)
    QStringList m_draftSavedPaths;
};
