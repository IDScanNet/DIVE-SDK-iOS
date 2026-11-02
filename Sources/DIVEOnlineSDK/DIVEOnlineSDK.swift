//
//  DIVEOnlineSDK.swift
//  DIVEOnlineSDK
//
//  Created by AKorotkov on 25.10.2022.
//

import UIKit
import IDScanCapture
import DIVESDKCommon
import IDSSystemInfo
import IDSLocationManager

@objc public class DIVEOnlineSDK: NSObject, IDIVESDK, IDScanIDCaptureDelegate {
    private let baseURL: String
    private let applicantID: String
    private let integrationID: String
    private let token: String
    private var captureSDK: IDScanIDCapture? = nil
    private let locMan = IDSLocationManager()
    private let network = DIVENetwork()
    private let theme: IDScanIDCaptureTheme
    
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
    
    @objc public init(applicantID: String, integrationID: String, token: String, baseURL: String, delegate: DIVESDKDelegate, theme: DIVESDKTheme? = nil) {
        self.applicantID = applicantID
        self.integrationID = integrationID
        self.token = token
        self.baseURL = baseURL
        self.delegate = delegate
        self.theme = IDScanIDCaptureTheme(theme)
    }
    
    // MARK: -
    
    @objc public func updateLocation() {
        self.locMan.updateLocation(handler: nil)
    }
    
    @objc public func loadConfiguration(handler block: @escaping (Error?) -> Void) {
        let url = "\(self.baseURL)/Integrations/\(self.integrationID)/Configuration"
        self.network.request(url: url, method: "GET", token: self.token) { result in
            switch result {
                case .success(let resultDic):
                    do {
                        if let jsonString = resultDic["jsonSettings"] as? String,
                           let data = jsonString.data(using: .utf8),
                           let jsonSettings = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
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
    
    private var additionalInfoRequestParams: [String : Any] {
        let sysInfo = IDSSystemInfo()
        
        var additionalInfo: [String : Any] = [:]
        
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
        if let moduleVersion = sysInfo.moduleVersion {
            deviceMetadata["clientVersion"] = moduleVersion
        }
        deviceMetadata["clientType"] = sysInfo.platform.lowercased()
        
        additionalInfo["deviceMetadata"] = deviceMetadata
        
        if let location = self.locMan.lastLocation {
            var geolocation: [String : Any] = [:]
            geolocation["latitude"] = location.coordinate.latitude
            geolocation["longitude"] = location.coordinate.longitude
            geolocation["accuracy"] = location.horizontalAccuracy
            
            additionalInfo["geolocation"] = geolocation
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
        
        additionalInfo["browserMetadata"] = ["screenInfo" : screenInfo]
        
        return additionalInfo
    }
    
    // MARK: -
    
    @objc public func start(from rootVC: UIViewController) {
        guard let captureSDK = self.captureSDK else {
            self.delegate?.diveSDKError(sdk: self, error: DIVEError.configIsNotReady)
            return
        }
        
        captureSDK.start(from: rootVC)
    }
    
    @objc public func sendData(data: DIVESDKData) {
        let url = "\(baseURL)/Validation"
        var params: [String : Any] = ["model" : data.requestParams, "applicantId": self.applicantID]
        params.merge(self.additionalInfoRequestParams) { (_, new) in new }
        self.network.request(url: url, method: "POST", parameters: params, token: self.token, completionHandler: { [weak self] result in
            guard let strongSelf = self else { return }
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
