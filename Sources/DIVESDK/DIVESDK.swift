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
    /// Passed to the initializer with the configuration, or to `loadConfiguration(applicantID:handler:)`.
    private var applicantID: String?
    private let integrationID: String?
    private let token: String
    private let theme: IDScanIDCaptureTheme
    private var captureSDK: IDScanIDCapture? = nil
    private let locMan = IDSLocationManager()
    private let network = DIVENetwork()
    private var isLoadingConfiguration = false
    private var isCheckingCompletion = false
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

    @objc public var ready: Bool {
        self.captureSDK != nil
    }

    /// The configuration is passed by the host.
    /// - Parameters:
    ///   - token: public key (pk), used for the `completed` and `attempts` requests.
    ///   - baseURL: DIVE API v5 base URL, `https://dive.idscan.net/api/v5` by default.
    @objc public init?(configuration: [String : Any], applicantID: String, token: String, baseURL: String? = nil, delegate: DIVESDKDelegate, theme: DIVESDKTheme? = nil) {
        self.applicantID = applicantID
        self.integrationID = nil
        self.token = token
        self.theme = IDScanIDCaptureTheme(theme)
        if let baseURL = baseURL {
            self.baseURL = baseURL
        }
        self.delegate = delegate
        super.init()
        self.captureSDK = IDScanIDCapture(delegate: self, configuration: configuration, theme: self.theme)
        self.captureSDK?.vibroFeedback = self.vibroFeedback
        self.captureSDK?.logs = self.logs
    }

    /// The configuration is loaded from the integration by `loadConfiguration(applicantID:handler:)`,
    /// one SDK can load it for different applicants.
    /// - Parameters:
    ///   - token: public key (pk), used for the `completed`, `configuration` and `attempts` requests.
    ///   - baseURL: DIVE API v5 base URL, `https://dive.idscan.net/api/v5` by default.
    @objc public init(integrationID: String, token: String, baseURL: String? = nil, delegate: DIVESDKDelegate, theme: DIVESDKTheme? = nil) {
        self.applicantID = nil
        self.integrationID = integrationID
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
    private func hasCorrectTokenAndIDs(method: String, applicantID: String?, integrationID: String? = nil) -> Bool {
        var problems: [String] = []
        if !self.token.hasPrefix("pk") {
            problems.append("the token must be a public key (it starts with \"pk\")")
        }
        if let applicantID = applicantID {
            if !Self.looksLikeGUID(applicantID) {
                problems.append("applicantID must be a GUID (lowercase latin letters, digits and dashes)")
            }
        } else {
            problems.append("applicantID is not set (call loadConfiguration first)")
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

    @objc public func loadConfiguration(applicantID: String, handler block: @escaping (Error?) -> Void) {
        guard let integrationID = self.integrationID else {
            // the configuration was passed to the initializer
            if self.ready {
                block(nil)
            } else {
                block(DIVEError.configIsNotReady)
            }
            return
        }
        guard !self.isLoadingConfiguration else {
            print("DIVESDK loadConfiguration: the configuration is already being loaded")
            return
        }
        guard self.hasCorrectTokenAndIDs(method: "loadConfiguration", applicantID: applicantID, integrationID: integrationID) else {
            block(DIVEError.somethingWentWrong())
            return
        }

        self.isLoadingConfiguration = true
        // a closed applicant does not need the configuration, so the applicant is checked first
        self.checkApplicantIsNotCompleted(applicantID: applicantID) { error in
            if let error = error {
                self.isLoadingConfiguration = false
                block(error)
                return
            }
            self.requestConfiguration(applicantID: applicantID, integrationID: integrationID) { error in
                self.isLoadingConfiguration = false
                block(error)
            }
        }
    }

    private func requestConfiguration(applicantID: String, integrationID: String, handler block: @escaping (Error?) -> Void) {
        let url = "\(self.baseURL)/applicants/\(applicantID)/integrations/\(integrationID)/configuration"
        self.network.request(url: url, method: "GET", token: self.token) { result in
            switch result {
                case .success(let resultDic):
                    do {
                        if let jsonString = resultDic["jsonSettings"] as? String,
                           let data = jsonString.data(using: .utf8),
                           let jsonSettings = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                            // the applicant and the configuration are replaced together
                            self.applicantID = applicantID
                            self.captureSDK = IDScanIDCapture(delegate: self, configuration: jsonSettings, theme: self.theme)
                            self.captureSDK?.vibroFeedback = self.vibroFeedback
                            self.captureSDK?.blurThreshold = self.blurThreshold
                            self.captureSDK?.logs = self.logs
                            block(nil)
                        } else {
                            block(DIVEError.somethingWentWrong())
                        }
                    } catch {
                        block(DIVEError.somethingWentWrong())
                    }
                case .failure(let error):
                    block(error)
            }
        }
    }

    // MARK: -

    /// The part of the `VerifyRequestV5` body that is not made from the captured data: `metaData`.
    private var additionalInfoRequestParams: [String : Any] {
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

        return ["metaData" : ["userAgent" : userAgent,
                              "frontEndMetadata" : NSNull(),
                              "otherMetadata" : otherMetadataString] as [String : Any]]
    }

    // MARK: -

    @objc public func start(from rootVC: UIViewController) {
        self.start(from: rootVC, contentInset: nil)
    }

    public func start(from rootVC: UIViewController, contentInset: UIEdgeInsets?) {
        guard let captureSDK = self.captureSDK else {
            self.delegate?.diveSDKError(sdk: self, error: DIVEError.configIsNotReady)
            return
        }
        // with `integrationID` the applicant has been checked by `loadConfiguration`
        guard self.integrationID == nil else {
            captureSDK.start(from: rootVC, contentInset: contentInset)
            return
        }
        guard !self.isCheckingCompletion else {
            print("DIVESDK start: the applicant is already being checked")
            return
        }
        guard self.hasCorrectTokenAndIDs(method: "start", applicantID: self.applicantID), let applicantID = self.applicantID else {
            self.delegate?.diveSDKError(sdk: self, error: DIVEError.somethingWentWrong())
            return
        }

        // the configuration was passed to the initializer, so the applicant is checked here
        self.isCheckingCompletion = true
        self.checkApplicantIsNotCompleted(applicantID: applicantID) { [weak self, weak rootVC] error in
            guard let self = self else { return }
            self.isCheckingCompletion = false

            if let error = error {
                self.delegate?.diveSDKError(sdk: self, error: error)
                return
            }
            guard let rootVC = rootVC else { return }
            captureSDK.start(from: rootVC, contentInset: contentInset)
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

    @objc public func sendData(data: DIVESDKData) {
        guard !self.isSendingData else {
            print("DIVESDK sendData: the data is already being sent")
            return
        }
        guard self.hasCorrectTokenAndIDs(method: "sendData", applicantID: self.applicantID), let applicantID = self.applicantID else {
            self.delegate?.diveSDKError(sdk: self, error: DIVEError.somethingWentWrong())
            return
        }

        self.isSendingData = true
        let url = "\(self.baseURL)/applicants/\(applicantID)/attempts"
        var params = data.requestParams
        params.merge(self.additionalInfoRequestParams) { (_, new) in new }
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
        let data = DIVESDKData(frontImage: result.frontImage, backImage: result.backImage, faceImage: result.faceImage, trackString: result.trackString, documentType: result.documentType, frontFrameProcessingTimeMs: result.frontFrameProcessingTimeMs, frontTotalStepTimeMs: result.frontTotalStepTimeMs, backFrameProcessingTimeMs: result.backFrameProcessingTimeMs, backTotalStepTimeMs: result.backTotalStepTimeMs, faceFramesProcessingTimeMs: result.faceFramesProcessingTimeMs, faceTotalStepTimeMs: result.faceTotalStepTimeMs)
        self.delegate?.diveSDKDataPrepaired(sdk: self, data: data)
    }

    public func idCaptureError(sdk: IDScanIDCapture, error: Error) {
        self.delegate?.diveSDKError(sdk: self, error: error)
    }
}
