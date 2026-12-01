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

/// How an image was obtained.
public enum DIVESDKCaptureMethod: Int {
    /// A file picked from the gallery.
    case upload = 0
    /// Autocapture by the camera.
    case autoCapture = 1
    /// The force capture button (there is no such button for the face step).
    case forceCapture = 2
}

/// The timings and capture methods are `nil` when the document has no such step (and no such image).
@objc public class DIVESDKData: NSObject {
    /// The applicant the data was captured for. `sendData` sends the data to this applicant.
    public let applicantID: String

    public let frontImage: UIImage?
    public let backImage: UIImage?
    public let faceImage: UIImage?
    /// The barcode (PDF417) or MRZ text, base64.
    public let trackString: String?
    /// The PDF417 parameters (columns, rows, error correction level, corner points), base64. `nil` when there is no PDF417 (MRZ, no track string).
    public let barcodeParams: String?
    public let documentType: Int

    public let frontFrameProcessingTimeMs: Int?
    public let frontTotalStepTimeMs: Int?
    public let backFrameProcessingTimeMs: Int?
    public let backTotalStepTimeMs: Int?
    public let faceFramesProcessingTimeMs: Int?
    public let faceTotalStepTimeMs: Int?

    public let frontCaptureMethod: DIVESDKCaptureMethod?
    public let backCaptureMethod: DIVESDKCaptureMethod?
    public let faceCaptureMethod: DIVESDKCaptureMethod?

    public init(applicantID: String, frontImage: UIImage? = nil, backImage: UIImage? = nil, faceImage: UIImage? = nil, trackString: String? = nil, barcodeParams: String? = nil, documentType: Int, frontFrameProcessingTimeMs: Int? = nil, frontTotalStepTimeMs: Int? = nil, backFrameProcessingTimeMs: Int? = nil, backTotalStepTimeMs: Int? = nil, faceFramesProcessingTimeMs: Int? = nil, faceTotalStepTimeMs: Int? = nil, frontCaptureMethod: DIVESDKCaptureMethod? = nil, backCaptureMethod: DIVESDKCaptureMethod? = nil, faceCaptureMethod: DIVESDKCaptureMethod? = nil) {
        self.applicantID = applicantID
        self.frontImage = frontImage
        self.backImage = backImage
        self.faceImage = faceImage
        self.trackString = trackString
        self.barcodeParams = barcodeParams
        self.documentType = documentType
        self.frontFrameProcessingTimeMs = frontFrameProcessingTimeMs
        self.frontTotalStepTimeMs = frontTotalStepTimeMs
        self.backFrameProcessingTimeMs = backFrameProcessingTimeMs
        self.backTotalStepTimeMs = backTotalStepTimeMs
        self.faceFramesProcessingTimeMs = faceFramesProcessingTimeMs
        self.faceTotalStepTimeMs = faceTotalStepTimeMs
        self.frontCaptureMethod = frontCaptureMethod
        self.backCaptureMethod = backCaptureMethod
        self.faceCaptureMethod = faceCaptureMethod
    }
}

extension DIVESDKData {
    /// `metaData.captureMethod`: one digit per sent image in the order front, back, face.
    /// An image without a method is skipped. `nil` (the field is not sent) if there are no digits at all.
    var captureMethod: String? {
        var digits = ""
        for (image, method) in [(self.frontImage, self.frontCaptureMethod), (self.backImage, self.backCaptureMethod), (self.faceImage, self.faceCaptureMethod)] {
            if image != nil, let method = method {
                digits += String(method.rawValue)
            }
        }
        return digits.isEmpty ? nil : digits
    }
}

/// For Objective-C hosts, which cannot read the properties and cannot call the Swift `init`:
/// the data is created from and read as a dictionary with the keys of the properties
/// (`applicantID`, `documentType`, `frontImage`, `backImage`, `faceImage`, `trackString`, `barcodeParams`, the timings and the capture methods).
extension DIVESDKData {
    /// `applicantID` (string) and `documentType` (number) are required, otherwise the result is `nil`.
    /// The timings and the capture methods are numbers (the methods are 0, 1, 2), a value of a wrong type is ignored.
    @available(swift, obsoleted: 1.0, message: "For Objective-C only")
    @objc public convenience init?(dictionary: [String : Any]) {
        guard let applicantID = dictionary["applicantID"] as? String,
              let documentType = (dictionary["documentType"] as? NSNumber)?.intValue else {
            print("DIVESDKData init(dictionary:): applicantID (string) and documentType (number) are required")
            return nil
        }

        func number(_ key: String) -> Int? {
            (dictionary[key] as? NSNumber)?.intValue
        }
        func method(_ key: String) -> DIVESDKCaptureMethod? {
            number(key).flatMap { DIVESDKCaptureMethod(rawValue: $0) }
        }

        self.init(applicantID: applicantID,
                  frontImage: dictionary["frontImage"] as? UIImage,
                  backImage: dictionary["backImage"] as? UIImage,
                  faceImage: dictionary["faceImage"] as? UIImage,
                  trackString: dictionary["trackString"] as? String,
                  barcodeParams: dictionary["barcodeParams"] as? String,
                  documentType: documentType,
                  frontFrameProcessingTimeMs: number("frontFrameProcessingTimeMs"),
                  frontTotalStepTimeMs: number("frontTotalStepTimeMs"),
                  backFrameProcessingTimeMs: number("backFrameProcessingTimeMs"),
                  backTotalStepTimeMs: number("backTotalStepTimeMs"),
                  faceFramesProcessingTimeMs: number("faceFramesProcessingTimeMs"),
                  faceTotalStepTimeMs: number("faceTotalStepTimeMs"),
                  frontCaptureMethod: method("frontCaptureMethod"),
                  backCaptureMethod: method("backCaptureMethod"),
                  faceCaptureMethod: method("faceCaptureMethod"))
    }

    /// The data as a dictionary; the values that are absent (`nil`) are omitted.
    @available(swift, obsoleted: 1.0, message: "For Objective-C only")
    @objc public var dictionaryRepresentation: [String : Any] {
        var result: [String : Any] = ["applicantID" : self.applicantID, "documentType" : self.documentType]
        func put(_ key: String, _ value: Any?) {
            if let value = value {
                result[key] = value
            }
        }

        put("frontImage", self.frontImage)
        put("backImage", self.backImage)
        put("faceImage", self.faceImage)
        put("trackString", self.trackString)
        put("barcodeParams", self.barcodeParams)
        put("frontFrameProcessingTimeMs", self.frontFrameProcessingTimeMs)
        put("frontTotalStepTimeMs", self.frontTotalStepTimeMs)
        put("backFrameProcessingTimeMs", self.backFrameProcessingTimeMs)
        put("backTotalStepTimeMs", self.backTotalStepTimeMs)
        put("faceFramesProcessingTimeMs", self.faceFramesProcessingTimeMs)
        put("faceTotalStepTimeMs", self.faceTotalStepTimeMs)
        put("frontCaptureMethod", self.frontCaptureMethod?.rawValue)
        put("backCaptureMethod", self.backCaptureMethod?.rawValue)
        put("faceCaptureMethod", self.faceCaptureMethod?.rawValue)
        return result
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

        // `data` and `barcodeParams` are separate base64 fields; `barcodeParams` alone is not sent (the server needs `data`)
        var trackString: Any = NSNull()
        if let track = self.trackString, !track.isEmpty {
            trackString = ["data" : track, "barcodeParams" : self.barcodeParams.flatMap { $0.isEmpty ? nil : $0 } ?? NSNull()] as [String : Any]
        }
        model["trackString"] = trackString
        model["documentType"] = self.documentType

        let isOcrEnabled = self.frontImage != nil
        let verifyFace = self.frontImage != nil && self.faceImage != nil
        let isBackOrSecondImageProcessingEnabled = self.documentType == IDScanIDCaptureDocumentType.passport.asNum || self.backImage != nil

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
