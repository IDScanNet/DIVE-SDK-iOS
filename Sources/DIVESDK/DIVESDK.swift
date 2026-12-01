//
//  DIVESDK.swift
//  DIVESDK
//
//  Created by AKorotkov on 20.12.2022.
//

import UIKit
import IDScanCapture
import IDSSystemInfo
import IDSLocationManager

@objc public class DIVESDK: NSObject, IDIVESDK, IDScanIDCaptureDelegate {
    private var baseURL = "https://dive.idscan.net/api/v5"
    private let token: String
    private let theme: IDScanIDCaptureTheme
    /// Made by `prepare`. After `start` it is the running capture, it stays until the next `prepare`.
    private var captureSDK: IDScanIDCapture? = nil
    /// The applicant of `captureSDK`. It is put into the captured data, `sendData` does not use it.
    private var applicantID: String?
    /// `true` after a successful `prepare` until `start` uses it up.
    private var isPrepared = false
    private let locMan = IDSLocationManager()
    private let network = DIVENetwork()
    private var isPreparing = false
    private var isSendingData = false

    @objc private weak var delegate: DIVESDKDelegate?

    @objc public var vibroFeedback = true {
        didSet {
            self.captureSDK?.vibroFeedback = self.vibroFeedback
        }
    }
    @objc public var blurThreshold = 0.3 {
        didSet {
            self.captureSDK?.blurThreshold = self.blurThreshold
        }
    }
    @objc public var logs = false {
        didSet {
            self.captureSDK?.logs = self.logs
        }
    }

    /// `true` after a successful `prepare` until `start` uses it up: every `start` needs its own `prepare`.
    @objc public var ready: Bool {
        self.isPrepared
    }

    /// `true` while the capture screens are shown, including the consent alert and the lists of countries and documents.
    /// A result does not close them: call `close()`. Can be read from any thread.
    @objc public var isOpen: Bool {
        self.captureSDK?.isOpen ?? false
    }

    /// - Parameters:
    ///   - token: public key (pk), used for the `completed`, `configuration` and `attempts` requests.
    ///   - baseURL: DIVE API v5 base URL, `https://dive.idscan.net/api/v5` by default.
    @objc public init(token: String, baseURL: String? = nil, delegate: DIVESDKDelegate, theme: DIVESDKTheme? = nil) {
        self.token = token
        if let baseURL = baseURL {
            self.baseURL = baseURL
        }
        self.delegate = delegate
        self.theme = IDScanIDCaptureTheme(theme)
    }

    // MARK: -

    private static func looksLikeGUID(_ string: String) -> Bool {
        string.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil
    }

    /// Checks that the token is a public key and the IDs look like GUIDs (lowercase latin letters, digits and dashes).
    /// If something is wrong, prints what exactly to the console for the developer.
    private func hasCorrectTokenAndIDs(method: String, applicantID: String, integrationID: String? = nil) -> Bool {
        var problems: [String] = []
        if !self.token.hasPrefix("pk") {
            problems.append("the token must be a public key (it starts with \"pk\")")
        }
        if !Self.looksLikeGUID(applicantID) {
            problems.append("applicantID must be a GUID (lowercase latin letters, digits and dashes)")
        }
        if let integrationID = integrationID, !Self.looksLikeGUID(integrationID) {
            problems.append("integrationID must be a GUID (lowercase latin letters, digits and dashes)")
        }
        if problems.isEmpty {
            return true
        }
        print("DIVESDK \(method): \(problems.joined(separator: "; "))")
        return false
    }

    // MARK: -

    @objc public func updateLocation() {
        self.locMan.updateLocation(handler: nil)
    }

    // MARK: - Prepare

    /// Prepares the capture for the applicant: checks that the applicant is not completed and creates the capture
    /// with the configuration of the host. `start` can be called in `handler`. The errors come to `handler`.
    /// A call while the capture is open or another `prepare` is running is ignored, `handler` is not called.
    @objc public func prepare(applicantID: String, configuration: [String : Any], handler block: @escaping (Error?) -> Void) {
        self.performPrepare(applicantID: applicantID, integrationID: nil, handler: block) { completion in
            completion(.success(configuration))
        }
    }

    /// The same, but the configuration is loaded from the integration.
    @objc public func prepare(applicantID: String, integrationID: String, handler block: @escaping (Error?) -> Void) {
        self.performPrepare(applicantID: applicantID, integrationID: integrationID, handler: block) { completion in
            self.requestConfiguration(applicantID: applicantID, integrationID: integrationID, handler: completion)
        }
    }

    private func performPrepare(applicantID: String, integrationID: String?, handler block: @escaping (Error?) -> Void,
                         configuration getConfiguration: @escaping (@escaping (Result<[String : Any], Error>) -> Void) -> Void) {
        // a new capture must not replace the one that owns the screens that are shown
        guard !self.isOpen else {
            print("DIVESDK prepare: the capture is open")
            return
        }
        guard !self.isPreparing else {
            print("DIVESDK prepare: the preparation is already running")
            return
        }
        // a failed prepare must not leave the previous one: `start` would capture for the previous applicant
        self.isPrepared = false
        guard self.hasCorrectTokenAndIDs(method: "prepare", applicantID: applicantID, integrationID: integrationID) else {
            block(DIVEError.somethingWentWrong())
            return
        }

        self.isPreparing = true
        let finish: (Error?) -> Void = { error in
            self.isPreparing = false
            block(error)
        }

        // a closed applicant does not need the configuration, so the applicant is checked first
        self.checkApplicantIsNotCompleted(applicantID: applicantID) { error in
            if let error = error {
                finish(error)
                return
            }

            getConfiguration { result in
                switch result {
                    case .failure(let error):
                        finish(error)
                    case .success(let configuration):
                        let capture = IDScanIDCapture(delegate: self, configuration: configuration, theme: self.theme)
                        if let reason = capture.configurationError {
                            finish(DIVEError.custom(reason))
                            return
                        }
                        capture.vibroFeedback = self.vibroFeedback
                        capture.blurThreshold = self.blurThreshold
                        capture.logs = self.logs

                        // the applicant and the capture are replaced together
                        self.applicantID = applicantID
                        self.captureSDK = capture
                        self.isPrepared = true
                        finish(nil)
                }
            }
        }
    }

    private func checkApplicantIsNotCompleted(applicantID: String, handler block: @escaping (Error?) -> Void) {
        let url = "\(self.baseURL)/applicants/\(applicantID)/completed"
        self.network.request(url: url, method: "GET", token: self.token) { result in
            switch result {
                case .success(let resultDic):
                    guard let isCompleted = resultDic["isCompleted"] as? Bool else {
                        block(DIVEError.somethingWentWrong())
                        return
                    }
                    block(isCompleted ? DIVEError.applicantIsCompleted : nil)
                case .failure(let error):
                    block(error)
            }
        }
    }

    private func requestConfiguration(applicantID: String, integrationID: String, handler block: @escaping (Result<[String : Any], Error>) -> Void) {
        let url = "\(self.baseURL)/applicants/\(applicantID)/integrations/\(integrationID)/configuration"
        self.network.request(url: url, method: "GET", token: self.token) { result in
            switch result {
                case .success(let resultDic):
                    do {
                        if let jsonString = resultDic["jsonSettings"] as? String,
                           let data = jsonString.data(using: .utf8),
                           let jsonSettings = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                            block(.success(jsonSettings))
                        } else {
                            block(.failure(DIVEError.somethingWentWrong()))
                        }
                    } catch {
                        block(.failure(DIVEError.somethingWentWrong()))
                    }
                case .failure(let error):
                    block(.failure(error))
            }
        }
    }

    // MARK: -

    /// The part of the `VerifyRequestV5` body that is not made from the captured data: `metaData`.
    private func additionalInfoRequestParams(for data: DIVESDKData) -> [String : Any] {
        let sysInfo = IDSSystemInfo()
        let device = UIDevice.current
        let userAgent = "DIVESDK-iOS/\(sysInfo.moduleVersion ?? "unknown") (\(device.systemName) \(device.systemVersion); \(device.model))"

        var otherMetadata: [String : Any] = [:]

        otherMetadata["clientType"] = "Ios"
        if let moduleVersion = sysInfo.moduleVersion {
            otherMetadata["clientVersion"] = moduleVersion
        }

        var deviceMetadata: [String : Any] = [:]
        deviceMetadata["vpnUsage"] = sysInfo.isConnectedToVPN
        deviceMetadata["timeZone"] = sysInfo.currentTimeZone
        deviceMetadata["jailBreak"] = sysInfo.isJailBroken
        if let systemLanguage = sysInfo.systemLanguage {
            deviceMetadata["systemLanguage"] = systemLanguage
        }
        if let appLanguage = sysInfo.appLanguage {
            deviceMetadata["userLanguage"] = appLanguage
        }

        otherMetadata["deviceMetadata"] = deviceMetadata

        if let location = self.locMan.lastLocation {
            var geolocation: [String : Any] = [:]
            geolocation["latitude"] = location.coordinate.latitude
            geolocation["longitude"] = location.coordinate.longitude
            geolocation["accuracy"] = location.horizontalAccuracy

            otherMetadata["geolocation"] = geolocation
        }

        var screenInfo: [String : Any] = [:]
        screenInfo["width"] = sysInfo.screenSize.width
        screenInfo["height"] = sysInfo.screenSize.height
        switch sysInfo.deviceOrientation {
            case .portrait:
                screenInfo["orientationType"] = "portrait-primary"
            case .portraitUpsideDown:
                screenInfo["orientationType"] = "portrait-secondary"
            case .landscapeLeft:
                screenInfo["orientationType"] = "landscape-primary"
            case .landscapeRight:
                screenInfo["orientationType"] = "landscape-secondary"
            default: break
        }

        otherMetadata["browserMetadata"] = ["screenInfo" : screenInfo]

        // `metaData.otherMetadata` is a JSON string
        var otherMetadataString = "{}"
        if let data = try? JSONSerialization.data(withJSONObject: otherMetadata, options: []),
           let string = String(data: data, encoding: .utf8) {
            otherMetadataString = string
        }

        var metaData: [String : Any] = ["userAgent" : userAgent,
                                        "frontEndMetadata" : NSNull(),
                                        "otherMetadata" : otherMetadataString]
        if let captureMethod = data.captureMethod {
            metaData["captureMethod"] = captureMethod
        }

        return ["metaData" : metaData]
    }

    // MARK: -

    @objc public func start(from rootVC: UIViewController) {
        self.start(from: rootVC, contentInset: nil)
    }

    /// Needs a successful `prepare`, otherwise `configIsNotReady` comes to the delegate. A started capture uses the
    /// preparation up: the next `start` needs a new `prepare`.
    public func start(from rootVC: UIViewController, contentInset: UIEdgeInsets?) {
        guard !self.isOpen else {
            print("DIVESDK start: the capture is already open")
            return
        }
        guard self.isPrepared, let captureSDK = self.captureSDK else {
            self.delegate?.diveSDKError(sdk: self, error: DIVEError.configIsNotReady)
            return
        }

        captureSDK.start(from: rootVC, contentInset: contentInset)
        if captureSDK.isOpen {
            self.isPrepared = false
        }
    }

    /// Sends the data to the applicant it was captured for (`data.applicantID`), it does not depend on `prepare`.
    @objc public func sendData(data: DIVESDKData) {
        guard !self.isSendingData else {
            print("DIVESDK sendData: the data is already being sent")
            return
        }
        guard self.hasCorrectTokenAndIDs(method: "sendData", applicantID: data.applicantID) else {
            self.delegate?.diveSDKError(sdk: self, error: DIVEError.somethingWentWrong())
            return
        }

        self.isSendingData = true
        let url = "\(self.baseURL)/applicants/\(data.applicantID)/attempts"
        var params = data.requestParams
        params.merge(self.additionalInfoRequestParams(for: data)) { (_, new) in new }
        self.network.request(url: url, method: "POST", parameters: params, token: self.token, completionHandler: { [weak self] result in
            guard let strongSelf = self else { return }
            strongSelf.isSendingData = false
            switch result {
                case .success(let data):
                    strongSelf.delegate?.diveSDKResult(sdk: strongSelf, result: data)
                case .failure(let error):
                    strongSelf.delegate?.diveSDKError(sdk: strongSelf, error: error)
            }
        }, progressHandler: { [weak self] progress, time in
            guard let strongSelf = self else { return }
            strongSelf.delegate?.diveSDKSendingDataProgress(sdk: strongSelf, progress: progress, requestTime: time)
        })
    }

    @objc public func close() {
        self.captureSDK?.close()
    }

    // MARK: - IDScanIDCaptureDelegate

    public func idCaptureResult(sdk: IDScanIDCapture, result: IDScanIDCaptureResult) {
        let data = DIVESDKData(applicantID: self.applicantID ?? "",
                               frontImage: result.frontImage, backImage: result.backImage, faceImage: result.faceImage, trackString: result.trackString, barcodeParams: result.barcodeParams, documentType: result.documentType,
                               frontFrameProcessingTimeMs: result.frontFrameProcessingTimeMs, frontTotalStepTimeMs: result.frontTotalStepTimeMs,
                               backFrameProcessingTimeMs: result.backFrameProcessingTimeMs, backTotalStepTimeMs: result.backTotalStepTimeMs,
                               faceFramesProcessingTimeMs: result.faceFramesProcessingTimeMs, faceTotalStepTimeMs: result.faceTotalStepTimeMs,
                               frontCaptureMethod: DIVESDKCaptureMethod(result.frontCaptureMethod),
                               backCaptureMethod: DIVESDKCaptureMethod(result.backCaptureMethod),
                               faceCaptureMethod: DIVESDKCaptureMethod(result.faceCaptureMethod))
        self.delegate?.diveSDKDataPrepaired(sdk: self, data: data)
    }

    public func idCaptureError(sdk: IDScanIDCapture, error: Error) {
        self.delegate?.diveSDKError(sdk: self, error: error)
    }
}

extension DIVESDKCaptureMethod {
    init?(_ method: IDScanIDCaptureMethod?) {
        guard let method = method else { return nil }
        self.init(rawValue: method.rawValue)
    }
}
