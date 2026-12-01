// Writes an XCTestConfiguration archive for running WebDriverAgent's tests without an IDE
// (reportResultsToIDE = NO), using Xcode's own XCTestConfiguration class.
//   swift make-xctestconfig.swift APP_PATH_ON_DEVICE OUT_FILE
import Foundation

let app = CommandLine.arguments[1]
let out = CommandLine.arguments[2]
let dev = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]!
let candidates = [
  "\(dev)/Platforms/MacOSX.platform/Developer/Library/PrivateFrameworks/XCTestCore.framework",
  "\(dev)/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework",
]
for p in candidates { if let b = Bundle(path: p) { print("load \(p): \(b.load())") } }
guard let cls = NSClassFromString("XCTestConfiguration") as? NSObject.Type else { fatalError("no XCTestConfiguration class") }
let cfg = cls.init()
cfg.setValue(URL(fileURLWithPath: "\(app)/PlugIns/WebDriverAgentRunner.xctest"), forKey: "testBundleURL")
cfg.setValue(UUID(), forKey: "sessionIdentifier")
cfg.setValue(false, forKey: "reportResultsToIDE")
cfg.setValue(true, forKey: "initializeForUITesting")
cfg.setValue(true, forKey: "testsMustRunOnMainThread")
cfg.setValue(false, forKey: "reportActivities")
cfg.setValue("WebDriverAgentRunner", forKey: "productModuleName")
cfg.setValue("\(app)/Frameworks/XCTAutomationSupport.framework", forKey: "automationFrameworkPath")
print(cfg.description)
let data = try NSKeyedArchiver.archivedData(withRootObject: cfg, requiringSecureCoding: false)
try data.write(to: URL(fileURLWithPath: out))
print("wrote \(data.count) bytes to \(out)")
