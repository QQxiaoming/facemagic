#include "controller.h"

#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    app.setDesktopFileName(QStringLiteral("com.facemagic.app"));
    QCoreApplication::setOrganizationName("FaceMagic");
    QCoreApplication::setApplicationName("FaceMagic");

    QQmlApplicationEngine engine;
    auto *provider = new ResultProvider;
    Controller controller(provider);
    engine.addImageProvider("result", provider);
    engine.rootContext()->setContextProperty("faceMagic", &controller);
    engine.load(QUrl(QStringLiteral("qrc:/Main.qml")));
    if (engine.rootObjects().isEmpty()) return 1;
    return app.exec();
}
