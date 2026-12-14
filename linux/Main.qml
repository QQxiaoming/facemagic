import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtMultimedia
import org.kde.kirigami as Kirigami

Kirigami.ApplicationWindow {
    id: window
    title: "FaceMagic"
    width: 1100
    height: 760
    minimumWidth: 620
    minimumHeight: 540

    pageStack.initialPage: Kirigami.Page {
        title: "人脸融合"

        Controls.ScrollView {
            anchors.fill: parent
            contentWidth: availableWidth

            ColumnLayout {
                width: parent.width
                spacing: Kirigami.Units.largeSpacing

                Controls.GroupBox {
                    title: "模型与设置"
                    Layout.fillWidth: true
                    ColumnLayout {
                        anchors.fill: parent
                        Controls.Label {
                            text: "模型目录：" + faceMagic.modelDirectory
                            Layout.fillWidth: true
                            wrapMode: Text.WrapAnywhere
                        }
                        Controls.Label {
                            text: faceMagic.modelStatus + " · 推理设备：CPU"
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                        }
                        Controls.Label {
                            text: "模板目录：" + faceMagic.templateDirectory
                            Layout.fillWidth: true
                            wrapMode: Text.WrapAnywhere
                        }
                        RowLayout {
                            Controls.Button {
                                text: "选择模型目录"
                                enabled: !faceMagic.busy
                                onClicked: modelDialog.open()
                            }
                            Controls.Button {
                                text: "重新检查"
                                enabled: !faceMagic.busy
                                onClicked: faceMagic.refreshModels()
                            }
                        }
                    }
                }

                Controls.GroupBox {
                    title: "输入"
                    Layout.fillWidth: true
                    ColumnLayout {
                        anchors.fill: parent
                        RowLayout {
                            Controls.Button {
                                text: "选择源人脸照片"
                                enabled: !faceMagic.busy
                                onClicked: sourceDialog.open()
                            }
                            Controls.Button {
                                text: "从模板选择"
                                enabled: !faceMagic.busy
                                onClicked: templateDialog.open()
                            }
                            Controls.Button {
                                text: "选择目标照片"
                                enabled: !faceMagic.busy
                                onClicked: targetImageDialog.open()
                            }
                            Controls.Button {
                                text: "选择目标视频"
                                enabled: !faceMagic.busy
                                onClicked: targetVideoDialog.open()
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 220
                                color: Kirigami.Theme.alternateBackgroundColor
                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    source: faceMagic.source
                                    fillMode: Image.PreserveAspectFit
                                    autoTransform: true
                                }
                                Controls.Label {
                                    anchors.centerIn: parent
                                    text: "源人脸"
                                    visible: faceMagic.source.toString() === ""
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 220
                                color: Kirigami.Theme.alternateBackgroundColor
                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    source: faceMagic.targetVideo ? "" : faceMagic.target
                                    fillMode: Image.PreserveAspectFit
                                    autoTransform: true
                                }
                                VideoOutput {
                                    id: inputVideo
                                    anchors.fill: parent
                                    anchors.margins: 4
                                    visible: faceMagic.targetVideo
                                    fillMode: VideoOutput.PreserveAspectFit
                                }
                                Controls.Label {
                                    anchors.centerIn: parent
                                    text: "目标照片或视频"
                                    visible: faceMagic.target.toString() === ""
                                }
                            }
                        }
                        RowLayout {
                            Controls.Button {
                                text: "开始融合"
                                enabled: !faceMagic.busy
                                onClicked: faceMagic.start()
                            }
                            Controls.Button {
                                text: "停止"
                                enabled: faceMagic.busy
                                onClicked: faceMagic.cancel()
                            }
                            Controls.ProgressBar {
                                Layout.fillWidth: true
                                value: faceMagic.progress
                            }
                        }
                        Controls.Label {
                            text: faceMagic.status
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                        }
                    }
                }

                Controls.GroupBox {
                    title: "结果"
                    Layout.fillWidth: true
                    ColumnLayout {
                        anchors.fill: parent
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 300
                            color: Kirigami.Theme.alternateBackgroundColor
                            Image {
                                anchors.fill: parent
                                anchors.margins: 4
                                visible: !faceMagic.resultVideo
                                source: "image://result/" + faceMagic.resultRevision
                                cache: false
                                fillMode: Image.PreserveAspectFit
                            }
                            VideoOutput {
                                id: resultVideo
                                anchors.fill: parent
                                anchors.margins: 4
                                visible: faceMagic.resultVideo
                                fillMode: VideoOutput.PreserveAspectFit
                            }
                            Controls.Label {
                                anchors.centerIn: parent
                                visible: !faceMagic.hasResult && !faceMagic.busy
                                text: "处理后的照片或视频将显示在这里"
                            }
                        }
                        RowLayout {
                            Controls.Button {
                                text: "播放 / 暂停"
                                visible: faceMagic.resultVideo
                                onClicked: resultPlayer.playbackState === MediaPlayer.PlayingState
                                           ? resultPlayer.pause() : resultPlayer.play()
                            }
                            Controls.Button {
                                text: "保存结果"
                                enabled: faceMagic.hasResult && !faceMagic.busy
                                onClicked: {
                                    if (faceMagic.resultVideo) videoSaveDialog.open()
                                    else imageSaveDialog.open()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    MediaPlayer {
        id: inputPlayer
        source: faceMagic.targetVideo && !faceMagic.busy ? faceMagic.target : ""
        videoOutput: inputVideo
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
