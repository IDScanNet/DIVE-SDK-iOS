//
//  DIVESDKModels.swift
//  DIVESDK
//
//  Created by AKorotkov on 20.12.2022.
//

import Foundation

@objc public protocol IDIVESDK {
    func sendData(data: DIVESDKData)
    func close()
}

@objc public protocol DIVESDKDelegate: AnyObject {
    func diveSDKResult(sdk: IDIVESDK, result: [String : Any])
    func diveSDKDataPrepaired(sdk: IDIVESDK, data: DIVESDKData)
    func diveSDKError(sdk: IDIVESDK, error: Error)
    func diveSDKSendingDataProgress(sdk: IDIVESDK, progress: Float, requestTime: TimeInterval)
}

public extension DIVESDKDelegate {
    func diveSDKSendingDataProgress(sdk: IDIVESDK, progress: Float, requestTime: TimeInterval) { }
}

public typealias DIVESDKResult = Result<[String : Any], Error>
@objc public class DIVESDKData: NSObject {
    public let frontImage: UIImage?
    public let backImage: UIImage?
    public let faceImage: UIImage?
    public let trackString: String?
    public let documentType: Int
    
    public let frontFrameProcessingTimeMs: Int
    public let frontTotalStepTimeMs: Int
    public let backFrameProcessingTimeMs: Int
    public let backTotalStepTimeMs: Int
    public let faceFramesProcessingTimeMs: Int
    public let faceTotalStepTimeMs: Int
    
    public init(frontImage: UIImage? = nil, backImage: UIImage? = nil, faceImage: UIImage? = nil, trackString: String? = nil, documentType: Int, frontFrameProcessingTimeMs: Int, frontTotalStepTimeMs: Int, backFrameProcessingTimeMs: Int, backTotalStepTimeMs: Int, faceFramesProcessingTimeMs: Int, faceTotalStepTimeMs: Int) {
        self.frontImage = frontImage
        self.backImage = backImage
        self.faceImage = faceImage
        self.trackString = trackString
        self.documentType = documentType
        self.frontFrameProcessingTimeMs = frontFrameProcessingTimeMs
        self.frontTotalStepTimeMs = frontTotalStepTimeMs
        self.backFrameProcessingTimeMs = backFrameProcessingTimeMs
        self.backTotalStepTimeMs = backTotalStepTimeMs
        self.faceFramesProcessingTimeMs = faceFramesProcessingTimeMs
        self.faceTotalStepTimeMs = faceTotalStepTimeMs
    }
}

public enum DIVEError: LocalizedError {
    case somethingWentWrong(Int? = nil)
    case configIsNotReady
    case applicantIsCompleted
    case custom(String)

    /// A short title for an alert, `nil` if the error has none.
    public var title: String? {
        switch self {
            case .applicantIsCompleted:
                return "Request closed"
            default:
                return nil
        }
    }

    public var errorDescription: String? {
        switch self {
            case .somethingWentWrong(let statusCode):
                if let statusCode = statusCode {
                    return "Something Went Wrong\n(statusCode: \(statusCode))"
                } else {
                    return "Something Went Wrong"
                }
            case .configIsNotReady:
                return "Configuration is not ready"
            case .applicantIsCompleted:
                return "This application is closed"
            case .custom(let text):
                return text
        }
    }
}

public class DIVENetwork {
    private var observation: NSKeyValueObservation?
    deinit {
        observation?.invalidate()
    }
    public init() { }
    
    public func request(url: String, method: String, parameters: [String: Any]? = nil, token: String? = nil, completionHandler: @escaping (DIVESDKResult) -> Void, progressHandler: ((Float, TimeInterval) -> Void)? = nil) {
        let configuration = URLSessionConfiguration.default
//        configuration.timeoutIntervalForRequest = 45
//        configuration.timeoutIntervalForResource = 45
        if let token = token {
            configuration.httpAdditionalHeaders = ["Authorization": "Bearer \(token)"]
        }
        let session = URLSession(configuration: configuration)
        
        let url = URL(string: url)!
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("application/json", forHTTPHeaderField: "Accept")
        
        let startTime = CFAbsoluteTimeGetCurrent()
        
        if let parameters = parameters {
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: parameters, options: .prettyPrinted)
            } catch _ { }
        }
        
        let task = session.dataTask(with: request as URLRequest, completionHandler: { data, response, error in
            DispatchQueue.main.async {
                if let error = error {
                    completionHandler(.failure(error))
                    return
                }
                
                if let data = data, let resultDic = self.parseData(data: data) {
                    if let response = response as? HTTPURLResponse, response.statusCode != 200 {
                        if let message = resultDic["message"] as? String {
                            completionHandler(.failure(DIVEError.custom(message)))
                        } else {
                            completionHandler(.failure(DIVEError.somethingWentWrong(response.statusCode)))
                        }
                        return
                    } else {
                        completionHandler(.success(resultDic))
                        return
                    }
                } else {
                    if let response = response as? HTTPURLResponse, response.statusCode != 200 {
                        completionHandler(.failure(DIVEError.somethingWentWrong(response.statusCode)))
                        return
                    }
                }
                
                completionHandler(.failure(DIVEError.somethingWentWrong()))
            }
        })
        
        if let progressHandler = progressHandler {
            self.observation = task.observe(\.countOfBytesSent) { progress, _ in
                let seconds = (CFAbsoluteTimeGetCurrent() - startTime)
                DispatchQueue.main.async {
                    progressHandler(Float(progress.countOfBytesSent) / Float(progress.countOfBytesExpectedToSend), seconds)
                }
            }
        }
        
        task.resume()
    }
    
    private func parseData(data: Data) -> [String: Any]? {
        do {
            let json = try JSONSerialization.jsonObject(with: data, options: [])
            if let resultDic = json as? [String: Any] {
                return resultDic
            } else {
                return nil
            }
        } catch {
            return nil
        }
    }
}

import IDScanCapture

@objc public class DIVESDKTheme: NSObject {
    var accentColor: UIColor
    var fontSizeModifier: CGFloat
    
    public init(accentColor: UIColor, fontSizeModifier: CGFloat) {
        self.accentColor = accentColor
        self.fontSizeModifier = fontSizeModifier
    }
}

extension IDScanIDCaptureTheme {
    public init(_ theme: DIVESDKTheme?) {
        if let theme = theme {
            self.init(accentColor: theme.accentColor, fontSizeModifier: theme.fontSizeModifier)
        } else {
            self.init()
        }
    }
}

public extension DIVESDKData {
    /// The part of the `VerifyRequestV5` body that is made from the captured data. `DIVESDK` adds the rest (`userAgent`, `metaData`).
    var requestParams: [String : Any] {
        var model: [String : Any] = [:]
        model["frontImage"] = self.frontImage?.toBase64() ?? NSNull()
        model["backOrSecondImage"] = self.backImage?.toBase64() ?? NSNull()
        model["faceImage"] = self.faceImage?.toBase64() ?? NSNull()

        // the captured track string is "<data>.<barcodeParams>", split on the first dot
        var trackString: Any = NSNull()
        if let track = self.trackString, !track.isEmpty {
            if let dot = track.firstIndex(of: ".") {
                trackString = ["data" : String(track[..<dot]), "barcodeParams" : String(track[track.index(after: dot)...])] as [String : Any]
            } else {
                trackString = ["data" : track, "barcodeParams" : NSNull()] as [String : Any]
            }
        }
        model["trackString"] = trackString
        model["documentType"] = self.documentType

        let isOcrEnabled = self.frontImage != nil
        let verifyFace = self.frontImage != nil && self.faceImage != nil
        // 2 - Passport
        let isBackOrSecondImageProcessingEnabled = self.documentType == 2 || self.backImage != nil

        model["overriddenSettings"] = ["isOCREnabled" : isOcrEnabled,
                                       "isBackOrSecondImageProcessingEnabled" : isBackOrSecondImageProcessingEnabled,
                                       "isFaceMatchEnabled" : verifyFace]

        return model
    }
}

import UIKit

internal extension UIImage {
    func toBase64() -> String {
        return self.jpegData(compressionQuality: 1)?.base64EncodedString() ?? ""
    }
}

extension Data {
    func jsonToDictionary() -> [String: Any]? {
        do {
            return try JSONSerialization.jsonObject(with: self, options: []) as? [String: Any]
        } catch {
            print(error.localizedDescription)
        }
        return nil
    }
}
