import Foundation

/// Tei 全部面向用户界面的本地化文案键。
/// 采用 `CaseIterable` 配合各语言表穷举 `switch`，由 Swift 编译器保证新增文案绝不漏翻任何语种。
public enum L10nKey: String, CaseIterable, Sendable {
    // MARK: - 菜单栏
    case statusTooltip               // %@ = appName, %@ = hotKey
    case menuCapture                 // %@ = hotKey
    case menuAutoSave
    case menuSaveLocation
    case menuChooseSaveDirectory
    case menuRevealInFinder
    case menuShowAllPins             // %d = pinCount
    case menuHideAllPins             // %d = pinCount
    case menuCloseAllPins
    case menuLanguage
    case menuLanguageFollowSystem    // %@ = resolved native language name
    case menuOCRSettings
    case menuOpenConfigFile
    case menuLaunchAtLogin
    case menuScreenPermissionSettings
    case menuQuit                    // %@ = appName

    // MARK: - 选区操作栏与圆角胶囊
    case toolbarScrollCapture
    case toolbarScrollCaptureTooltip
    case toolbarOCR
    case toolbarOCRTooltip
    case toolbarPin
    case toolbarPinTooltip
    case toolbarCopy
    case toolbarCopyTooltip
    case toolbarCancelTooltip
    case cornerRadiusLabel
    case cornerCircleLabel
    case cornerDialTooltip
    case hudCornerRadiusPx           // %d = radius px

    // MARK: - 长截屏控制与状态提示
    case scrollAutoStart
    case scrollAutoStartTooltip
    case scrollAutoPause
    case scrollAutoPauseTooltip
    case scrollHintManual
    case scrollHintAutoScrolling
    case scrollHintTooFast
    case scrollHintReachedBottom
    case scrollHintMaxHeight
    case accessibilityAlertTitle
    case accessibilityAlertMessage   // %@ = appName

    // MARK: - 贴图悬浮工具条与右键菜单
    case pinHideBorderTooltip
    case pinShowBorderTooltip
    case pinCopyTooltip
    case pinToggleOpacityTooltip
    case pinCloseTooltip
    case pinMenuCopyImage
    case pinMenuOCR
    case pinMenuResetZoom
    case pinMenuHideBorder
    case pinMenuShowBorder
    case pinMenuRestoreOpacity
    case pinMenuTranslucent
    case pinMenuDisableClickThrough
    case pinMenuEnableClickThrough
    case pinMenuClose

    // MARK: - 弹窗、目录选择与 Toast 反馈
    case permissionAlertTitle
    case permissionAlertMessage      // %@ = appName
    case permissionAlertOpenSettings
    case commonCancel
    case commonOK
    case pickerSaveDirectoryTitle
    case pickerSaveDirectoryPrompt
    case toastCopied
    case toastCopiedAndSaved
    case toastPinnedAndSaved
    case toastAutoSaveEnabled
    case toastAutoSaveDisabled
    case toastSavePathUpdated        // %@ = displayPath
    case toastLanguageSwitched       // %@ = languageName
    case toastConfigCorruptedBackedUp
    case errorCaptureFailedTitle
    case errorAutoSaveFailedTitle
    case errorConfigSaveFailedTitle
    case errorLaunchAtLoginTitle

    // MARK: - 领域错误描述
    case errorNoActiveDisplay
    case errorDisplayNotFound
    case errorPermissionDenied
    case errorImageCaptureFailed     // %@ = detail
    case errorSaveDirCreationFailed  // %@ = detail
    case errorImageEncodingFailed
    case errorImageWriteFailed       // %@ = detail
    // MARK: - 文字识别（OCR）
    case toastOCRRecognizing
    case toastOCRCopied
    case toastOCREmpty
    case ocrResultTitle
    case ocrCopyAll
    case ocrCopiedAll
    case ocrModeOverlay
    case ocrModeOverlayTooltip
    case ocrModeText
    case ocrModeTextTooltip
    case ocrMissingCredentialsTitle
    case ocrMissingCredentialsMessage
    case ocrOpenConfigButton
    case ocrSettingsTitle
    case ocrSettingsSubtitle
    case ocrSettingsTokenPlaceholder
    case ocrSettingsEndpointLabel
    case ocrEndpointAccurate
    case ocrEndpointAccurateBasic
    case ocrSettingsLanguageLabel
    case ocrLangAuto
    case ocrSettingsAutoCopy
    case ocrSettingsShowPanel
    case ocrSettingsSave
    case ocrSettingsSaveAndRun
    case toastOCRSettingsSaved
    case errorOCRFailedTitle
    case errorOCRInvalidCredentials
    case errorOCRImageEncodingFailed
    case errorOCRNetworkFailed       // %@ = detail
    case errorOCRAPIError            // %d = code, %@ = message

    // MARK: - 截图批注工具
    case toolbarAnnotate
    case toolbarAnnotateTooltip
    case annotationToolSelectTooltip
    case annotationToolBrushTooltip
    case annotationToolHighlighterTooltip
    case annotationToolArrowTooltip
    case annotationToolRectTooltip
    case annotationToolEllipseTooltip
    case annotationToolMosaicTooltip
    case annotationToolTextTooltip
    case annotationToolCounterTooltip
    case annotationToolMagnifierTooltip
    case annotationUndoTooltip
    case annotationRedoTooltip
    case annotationStrokeDialTooltip
    case annotationCustomColorTooltip
    case annotationOutlineTooltip
    case annotationOutlineTitle
    case annotationOutlineNone
    case annotationOutlineWidthLabel
    case annotationOpacityTooltip
    case annotationOpacityTitle

    // MARK: - 屏幕录制
    case toolbarRecord
    case toolbarRecordTooltip
    case menuRecordFullScreen        // %@ = recordHotKey
    case menuStopRecording               // %@ = elapsed
    case menuRecordingSaveLocation
    case menuRecordingMicrophone
    case menuRecordingQuality
    case recordQualityCompact
    case recordQualityBalanced
    case recordQualityHigh
    case recordMicOff
    case recordMicOn
    case recordMicSystemDefault          // %@ = deviceName
    case recordMicSystemDefaultFallback
    case recordMicToggleTooltip
    case recordMicSelectTooltip
    case recordStart
    case recordStartFullScreen
    case recordStartTooltip
    case recordStopAndSave
    case recordStopTooltip
    case recordMuteTooltip
    case recordUnmuteTooltip
    case toastRecordingSaved             // %@ = fileSize
    case toastRecordingPathUpdated       // %@ = path
    case micPermissionAlertTitle
    case micPermissionAlertMessage       // %@ = appName
    case errorRecordFailedTitle
    case errorMicPermissionDenied
    case errorRecordEmpty
    case errorRecordWriteFailed          // %@ = detail
    case menuRecordingSettings
    case menuRecordingFPS
    case menuRecordingSystemAudio
    case menuRecordingAutoFollow
    case menuRecordingAutoCopyFile
    case menuRevealLastRecording
    case menuPauseRecording
    case menuResumeRecording
    case recordSystemAudioTooltip
    case recordAutoFollow
    case recordAutoFollowTooltip
    case recordPause
    case recordResume
    case recordPauseTooltip
    case recordResumeTooltip
    case recordFocusZoomTooltip
    case toastRecordingProcessing        // %@ = percent text
    case toastRecordingSavedAndCopied    // %@ = fileSize
    case recordTargetFullScreen
    case recordTargetWindow
    case recordTargetRegion
    case recordStartWindow
    case recordPickWindowHint
    case recordCountdownTooltip
    case menuRecordingCountdown
    case recordRestartTooltip
    case recordDragBarTooltip
    case errorRecordWindowNotFound
    case menuDockPreview
    case dockPreviewMinimized
    case dockPreviewWindowCount          // %d = window count
    case dockPreviewPermissionTitle
    case dockPreviewPermissionMessage    // %@ = appName
    case dockPreviewCloseWindowTooltip
    case menuPinClipboard                // %@ = pinClipboardHotKey
    case toastClipboardEmpty
    case toastPinnedClipboardProgress    // %d = 1-based index, %d = total
    case pinMenuCopyText
    case pinMenuCopyAsImage
}
