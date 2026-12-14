import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtMultimedia
import org.kde.kirigami as Kirigami

Kirigami.ApplicationWindow {
    id: window
    title: "FaceMagic"
    width: 1180
    height: 800
    minimumWidth: 620
    minimumHeight: 540

    readonly property bool darkTheme: {
        const c = Kirigami.Theme.backgroundColor
        return c.r * 0.299 + c.g * 0.587 + c.b * 0.114 < 0.5
    }
    readonly property color panelColor: darkTheme ? "#e6303742" : "#e6ffffff"
    readonly property color insetColor: darkTheme ? "#665e6878" : "#729ca6bc"
    readonly property color outlineColor: darkTheme ? "#667e8b9b" : "#667f8b9f"
    readonly property color mutedColor: Kirigami.Theme.disabledTextColor
    readonly property color accentColor: darkTheme ? "#a5a3ff" : "#5856d6"

    component SoftButton: Controls.Button {
        id: button
        implicitHeight: 40
        hoverEnabled: true
        palette.buttonText: highlighted ? "white" : Kirigami.Theme.textColor
        opacity: enabled ? 1 : 0.55
        background: Rectangle {
            radius: 12
            color: button.highlighted
                   ? (button.down ? "#4846bc" : (button.hovered ? "#6a68e4" : "#5856d6"))
                   : (button.down ? window.outlineColor
                                  : (button.hovered ? window.insetColor : window.panelColor))
            border.color: button.visualFocus ? window.accentColor : window.outlineColor
        }
    }

    component MediaPicker: Rectangle {
        id: picker
        property string heading
        property string description
        property string emptyIcon
        property url imageSource
        property bool video: false
        property bool hasMedia: false
        property alias videoOutput: previewVideo
        property string alternateText
        signal chooseImage()
        signal chooseAlternate()

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: pickerLayout.implicitHeight + 20
        radius: 20
        color: window.panelColor
        border.color: window.outlineColor

        ColumnLayout {
            id: pickerLayout
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 170
                radius: 14
                color: window.insetColor
                clip: true
                Image {
                    anchors.fill: parent
                    source: picker.video ? "" : picker.imageSource
                    fillMode: Image.PreserveAspectFit
                    autoTransform: true
                    asynchronous: true
                }
                VideoOutput {
                    id: previewVideo
                    anchors.fill: parent
                    visible: picker.video
                    fillMode: VideoOutput.PreserveAspectFit
                }
                ColumnLayout {
                    anchors.centerIn: parent
                    visible: !picker.hasMedia
                    spacing: 8
                    Canvas {
                        id: placeholderIcon
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            ctx.strokeStyle = window.accentColor
                            ctx.lineWidth = 2
                            ctx.lineCap = "round"
                            ctx.lineJoin = "round"
                            if (picker.emptyIcon === "user-identity") {
                                ctx.beginPath()
                                ctx.arc(16, 10, 6, 0, Math.PI * 2)
                                ctx.moveTo(5, 28)
                                ctx.bezierCurveTo(5, 17, 27, 17, 27, 28)
                                ctx.stroke()
                            } else {
                                ctx.strokeRect(4, 5, 24, 22)
                                ctx.beginPath()
                                ctx.arc(12, 12, 2, 0, Math.PI * 2)
                                ctx.moveTo(5, 24)
                                ctx.lineTo(13, 17)
                                ctx.lineTo(17, 21)
                                ctx.lineTo(21, 17)
                                ctx.lineTo(27, 23)
                                ctx.stroke()
                            }
                        }
                        Connections {
                            target: window
                            function onAccentColorChanged() { placeholderIcon.requestPaint() }
                        }
                    }
                    Controls.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: "添加照片"
                        color: window.mutedColor
                    }
                }
            }
            Controls.Label {
                Layout.fillWidth: true
                text: picker.heading
                font.bold: true
            }
            Controls.Label {
                Layout.fillWidth: true
                text: picker.description
                color: window.mutedColor
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                wrapMode: Text.Wrap
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SoftButton {
                    Layout.fillWidth: true
                    text: picker.hasMedia && !picker.video ? "更换照片" : "选择照片"
                    enabled: !faceMagic.busy
                    onClicked: picker.chooseImage()
                }
                SoftButton {
                    Layout.fillWidth: true
                    text: picker.alternateText
                    enabled: !faceMagic.busy
                    onClicked: picker.chooseAlternate()
                }
            }
        }
    }

    pageStack.initialPage: Kirigami.Page {
        title: "FaceMagic"
        padding: 0

        background: Rectangle {
            gradient: Gradient {
                GradientStop { position: 0.0; color: window.darkTheme ? "#121730" : "#e6edfc" }
                GradientStop { position: 0.5; color: window.darkTheme ? "#14293b" : "#edf5fc" }
                GradientStop { position: 1.0; color: window.darkTheme ? "#143036" : "#def2f2" }
            }
        }

        Controls.ScrollView {
            id: scroll
            anchors.fill: parent
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: Math.min(scroll.availableWidth - 40, 1280)
                x: (scroll.availableWidth - width) / 2
                spacing: 20

                Item { Layout.preferredHeight: 2 }
                Controls.Label {
                    Layout.fillWidth: true
                    text: "选择源人脸照片和目标照片或视频，创建人脸融合效果。"
                    color: window.mutedColor
                    wrapMode: Text.Wrap
                }

                GridLayout {
                    id: workspace
                    readonly property bool expanded: width >= 850
                    Layout.fillWidth: true
                    columns: expanded ? 2 : 1
                    columnSpacing: 20
                    rowSpacing: 20

                    Rectangle {
                        id: consolePanel
                        Layout.row: workspace.expanded ? 0 : 1
                        Layout.column: 0
                        Layout.fillWidth: true
                        Layout.fillHeight: workspace.expanded
                        Layout.preferredWidth: workspace.expanded ? workspace.width * 0.3 : workspace.width
                        Layout.minimumWidth: workspace.expanded ? 270 : 0
                        implicitHeight: consoleLayout.implicitHeight + 36
                        radius: 20
                        color: window.panelColor
                        border.color: window.outlineColor

                        ColumnLayout {
                            id: consoleLayout
                            anchors.fill: parent
                            anchors.margins: 18
                            spacing: 12
                            Kirigami.Heading {
                                text: "融合控制台"
                                level: 3
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: modelLayout.implicitHeight + 24
                                radius: 16
                                color: window.insetColor
                                ColumnLayout {
                                    id: modelLayout
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 8
                                    Controls.Label {
                                        text: "本地模型"
                                        font.bold: true
                                    }
                                    Controls.Label {
                                        Layout.fillWidth: true
                                        text: faceMagic.modelStatus
                                        color: window.mutedColor
                                        wrapMode: Text.Wrap
                                    }
                                    Controls.Label {
                                        Layout.fillWidth: true
                                        text: "模型目录：" + faceMagic.modelDirectory
                                        color: window.mutedColor
                                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                                        wrapMode: Text.WrapAnywhere
                                    }
                                    SoftButton {
                                        Layout.fillWidth: true
                                        text: "选择模型目录"
                                        enabled: !faceMagic.busy
                                        onClicked: modelDialog.open()
                                    }
                                    SoftButton {
                                        Layout.fillWidth: true
                                        text: "重新检查模型"
                                        icon.name: "view-refresh"
                                        enabled: !faceMagic.busy
                                        onClicked: faceMagic.refreshModels()
                                    }
                                }
                            }
                            Controls.Label {
                                text: "推理设备"
                                font.bold: true
                            }
                            Controls.Label {
                                text: "CPU"
                                color: window.mutedColor
                            }
                            SoftButton {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 48
                                text: faceMagic.busy ? "停止处理" : "开始融合"
                                icon.name: faceMagic.busy ? "process-stop" : "media-playback-start"
                                highlighted: !faceMagic.busy
                                palette.highlight: window.accentColor
                                onClicked: faceMagic.busy ? faceMagic.cancel() : faceMagic.start()
                            }
                            Controls.Label {
                                Layout.fillWidth: true
                                text: faceMagic.status || "选择源人脸照片和目标媒体后即可开始，所有处理均在本机进行。"
                                color: window.mutedColor
                                wrapMode: Text.Wrap
                            }
                            Controls.ProgressBar {
                                Layout.fillWidth: true
                                visible: faceMagic.busy
                                value: faceMagic.progress
                                palette.highlight: window.accentColor
                            }
                            Controls.Label {
                                visible: faceMagic.busy
                                text: Math.round(faceMagic.progress * 100) + "%"
                                color: window.mutedColor
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }

                    ColumnLayout {
                        id: mediaColumn
                        Layout.row: 0
                        Layout.column: workspace.expanded ? 1 : 0
                        Layout.fillWidth: true
                        Layout.preferredWidth: workspace.expanded ? workspace.width * 0.7 : workspace.width
                        spacing: 12

                        Kirigami.Heading {
                            text: "输入选择"
                            level: 3
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            MediaPicker {
                                id: sourcePicker
                                heading: "源人脸"
                                description: "选择模板或自定义照片"
                                emptyIcon: "user-identity"
                                imageSource: faceMagic.source
                                hasMedia: faceMagic.source.toString() !== ""
                                alternateText: "从模板选择"
                                onChooseImage: sourceDialog.open()
                                onChooseAlternate: templateDialog.open()
                            }
                            MediaPicker {
                                id: targetPicker
                                heading: "目标媒体"
                                description: "选择照片或视频"
                                emptyIcon: "image-x-generic"
                                imageSource: faceMagic.target
                                video: faceMagic.targetVideo
                                hasMedia: faceMagic.target.toString() !== ""
                                alternateText: faceMagic.targetVideo ? "更换视频" : "选择视频"
                                onChooseImage: targetImageDialog.open()
                                onChooseAlternate: targetVideoDialog.open()
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: previewLayout.implicitHeight + 28
                            radius: 20
                            color: window.panelColor
                            border.color: window.outlineColor
                            ColumnLayout {
                                id: previewLayout
                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 10
                                Kirigami.Heading {
                                    text: "预览窗口"
                                    level: 3
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: workspace.expanded ? 300 : 220
                                    radius: 12
                                    color: "black"
                                    clip: true
                                    Image {
                                        anchors.fill: parent
                                        visible: !faceMagic.resultVideo
                                        source: "image://result/" + faceMagic.resultRevision
                                        cache: false
                                        fillMode: Image.PreserveAspectFit
                                    }
                                    VideoOutput {
                                        id: resultVideo
                                        anchors.fill: parent
                                        visible: faceMagic.resultVideo
                                        fillMode: VideoOutput.PreserveAspectFit
                                    }
                                    Controls.Label {
                                        anchors.centerIn: parent
                                        visible: !faceMagic.hasResult && !faceMagic.busy
                                        text: "融合结果将显示在这里"
                                        color: "#b7bfcc"
                                    }
                                }
                                Controls.Label {
                                    Layout.fillWidth: true
                                    text: "照片融合完成后显示结果；视频融合时显示实时结果帧。"
                                    color: window.mutedColor
                                    wrapMode: Text.Wrap
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    SoftButton {
                                        visible: faceMagic.resultVideo
                                        text: resultPlayer.playbackState === MediaPlayer.PlayingState ? "暂停" : "播放"
                                        icon.name: resultPlayer.playbackState === MediaPlayer.PlayingState
                                                   ? "media-playback-pause" : "media-playback-start"
                                        onClicked: resultPlayer.playbackState === MediaPlayer.PlayingState
                                                   ? resultPlayer.pause() : resultPlayer.play()
                                    }
                                    SoftButton {
                                        text: "保存结果"
                                        icon.name: "document-save-as"
                                        enabled: faceMagic.hasResult && !faceMagic.busy
                                        onClicked: {
                                            if (faceMagic.resultVideo) videoSaveDialog.open()
                                            else imageSaveDialog.open()
                                        }
                                    }
                                }
                            }
                        }
                        Controls.Label {
                            Layout.fillWidth: true
                            text: "模板目录：" + faceMagic.templateDirectory
                            color: window.mutedColor
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                }
                Item { Layout.preferredHeight: 12 }
            }
        }
    }

    MediaPlayer {
        id: inputPlayer
        source: faceMagic.targetVideo && !faceMagic.busy ? faceMagic.target : ""
        videoOutput: targetPicker.videoOutput
        audioOutput: AudioOutput { muted: true }
        loops: MediaPlayer.Infinite
        onSourceChanged: if (source.toString() !== "") play()
        onErrorOccurred: (error, errorString) => faceMagic.reportMediaError(errorString)
    }
    MediaPlayer {
        id: resultPlayer
        source: faceMagic.resultVideo ? faceMagic.resultUrl : ""
        videoOutput: resultVideo
        audioOutput: AudioOutput {}
        onSourceChanged: if (source.toString() !== "") play()
        onErrorOccurred: (error, errorString) => faceMagic.reportMediaError(errorString)
    }
    FolderDialog {
        id: modelDialog
        title: "选择模型目录"
        onAccepted: faceMagic.selectModelDirectory(selectedFolder)
    }
    FileDialog {
        id: sourceDialog
        title: "选择源人脸照片"
        nameFilters: ["图片 (*.png *.jpg *.jpeg *.webp *.bmp *.heic *.heif)", "所有文件 (*)"]
        onAccepted: faceMagic.selectSource(selectedFile)
    }
    FileDialog {
        id: targetImageDialog
        title: "选择目标照片"
        nameFilters: sourceDialog.nameFilters
        onAccepted: faceMagic.selectTarget(selectedFile, false)
    }
    FileDialog {
        id: templateDialog
        title: "从模板选择源人脸"
        currentFolder: faceMagic.templateDirectoryUrl
        nameFilters: sourceDialog.nameFilters
        onAccepted: faceMagic.selectSource(selectedFile)
    }
    FileDialog {
        id: targetVideoDialog
        title: "选择目标视频"
        nameFilters: ["视频 (*.mp4 *.mov *.mkv *.webm *.avi)", "所有文件 (*)"]
        onAccepted: faceMagic.selectTarget(selectedFile, true)
    }
    FileDialog {
        id: imageSaveDialog
        title: "保存结果图片"
        fileMode: FileDialog.SaveFile
        defaultSuffix: "png"
        nameFilters: ["PNG 图片 (*.png)"]
        onAccepted: faceMagic.saveResult(selectedFile)
    }
    FileDialog {
        id: videoSaveDialog
        title: "保存结果视频"
        fileMode: FileDialog.SaveFile
        defaultSuffix: "mp4"
        nameFilters: ["MP4 视频 (*.mp4)"]
        onAccepted: faceMagic.saveResult(selectedFile)
    }
}
