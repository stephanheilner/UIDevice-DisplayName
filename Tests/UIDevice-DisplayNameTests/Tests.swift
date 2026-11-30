//
//  The MIT License (MIT)
//
//  Copyright © 2023 Stephan Heilner
//
//  Permission is hereby granted, free of charge, to any person obtaining a copy
//  of this software and associated documentation files (the  Software), to deal
//  in the Software without restriction, including without limitation the rights
//  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//  copies of the Software, and to permit persons to whom the Software is
//  furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in
//  all copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED  AS IS, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
//  THE SOFTWARE.
//

#if canImport(CryptoKit)
    import CryptoKit
#endif
@testable import UIDevice_DisplayName
import XCTest

#if canImport(UIKit)

    import UIKit

    class Tests: XCTestCase {
        func testPrint() {
            print("Display name: \(UIDevice.current.displayName())")
        }

        private let remoteJSON = """
        {
            "deviceTypes": { "AppleRing": "Apple Ring" },
            "devices": {
                "AppleRing": [{ "AppleRing1,1": { "name": "(1st generation)" } }],
                "iPhone": [{ "iPhone99,1": { "name": "99", "type": "Global" } }, { "iPhone10,3": { "name": "Renamed" } }]
            }
        }
        """

        private let newerVersion = "2999-01-01"
        private let bundledURL = Bundle.uiDeviceDisplayName.url(forResource: "devices", withExtension: "json")
        private let bundledVersionURL = Bundle.uiDeviceDisplayName.url(forResource: "devices-version", withExtension: "json")

        private var directory: URL!
        private var cacheDirectory: URL {
            directory.appendingPathComponent("Caches", isDirectory: true)
        }

        override func setUpWithError() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        override func tearDownWithError() throws {
            try FileManager.default.removeItem(at: directory)
        }

        private func makeStore(cacheDirectory: URL? = nil) -> DeviceListStore {
            DeviceListStore(bundledURL: bundledURL, bundledVersionURL: bundledVersionURL, cacheDirectory: cacheDirectory ?? self.cacheDirectory)
        }

        private var bundledStore: DeviceListStore {
            DeviceListStore(bundledURL: bundledURL, bundledVersionURL: bundledVersionURL, cacheDirectory: nil)
        }

        private var bundledList: DeviceList {
            bundledStore.current
        }

        private func savedListURL(version: String) -> URL {
            cacheDirectory.appendingPathComponent("devices-\(version).json")
        }

        private func versionJSON(_ version: String) -> String {
            #"{"version": "\#(version)", "sha256": "0000"}"#
        }

        private func makeServer(versionFile: String?, list: String?) throws -> URL {
            let server = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
            if let versionFile {
                try Data(versionFile.utf8).write(to: server.appendingPathComponent("devices-version.json"))
            }
            if let list {
                try Data(list.utf8).write(to: server.appendingPathComponent("devices.json"))
            }
            return server
        }

        private func refresh(_ store: DeviceListStore, from baseURL: URL) -> Error? {
            let refreshed = expectation(description: "refreshed")
            var result: Error?
            store.refresh(from: baseURL) { error in
                result = error
                refreshed.fulfill()
            }
            wait(for: [refreshed], timeout: 5)
            return result
        }

        func testBundledDevicesResolve() {
            let list = makeStore().current
            XCTAssertEqual(list.displayName(for: "iPhone10,3", includeType: true), "iPhone X")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: true), "iPad Pro (11 inch) (Wi-Fi)")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: false), "iPad Pro (11 inch)")
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: true), "Unknown iPhone")
        }

        func testBundledVersionFileMatchesBundledList() throws {
            #if canImport(CryptoKit)
                guard #available(iOS 13, tvOS 13, *)
                else { throw XCTSkip("CryptoKit needs iOS 13") }

                let list = try Data(contentsOf: XCTUnwrap(bundledURL))
                let versionFile = try Data(contentsOf: XCTUnwrap(bundledVersionURL))
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: versionFile, options: []) as? [String: Any])
                let hash = SHA256.hash(data: list).map { String(format: "%02x", $0) }.joined()

                XCTAssertEqual(hash, json["sha256"] as? String, """
                devices.json changed without devices-version.json. Set "version" in \
                Sources/UIDevice-DisplayName/Resources/devices-version.json to today's date (YYYY-MM-DD) and set "sha256" to the output of \
                `shasum -a 256 Sources/UIDevice-DisplayName/Resources/devices.json`.
                """)
            #endif
        }

        func testBundledFamiliesKeyedByTypeResolve() {
            let list = bundledList
            XCTAssertEqual(list.displayName(for: "AppleTV14,1", includeType: true), "Apple TV 4K (3rd Gen, 2022)")
            XCTAssertEqual(list.displayName(for: "iPod9,1", includeType: true), "iPod Touch 7th Gen")
            XCTAssertEqual(list.displayName(for: "Watch7,12", includeType: true), "Apple Watch Ultra 3, 49 mm (Cellular)")
            XCTAssertEqual(list.displayName(for: "AudioAccessory11,1", includeType: true), "HomePod mini 2nd Gen")
        }

        func testPublicDisplayNameUsesStore() {
            let device = UIDevice.current
            XCTAssertEqual(device.displayName(deviceIdentifier: "iPad8,1"), "iPad Pro (11 inch) (Wi-Fi)")
            XCTAssertEqual(device.displayName(includeType: false, deviceIdentifier: "iPad8,1"), "iPad Pro (11 inch)")
            XCTAssertEqual(device.displayName(deviceIdentifier: "Watch7,12"), "Apple Watch Ultra 3, 49 mm (Cellular)")
            XCTAssertEqual(device.displayName(deviceIdentifier: "iPhone99,1"), "Unknown iPhone")
            XCTAssertEqual(device.displayName(deviceIdentifier: "Pixel8,1"), "Pixel8,1")
        }

        func testRemoteListAddsDevicesAndKeepsBundledOnes() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8), version: newerVersion)

            let list = store.current
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: true), "iPhone 99 (Global)")
            XCTAssertEqual(list.displayName(for: "AppleRing1,1", includeType: true), "Apple Ring (1st generation)")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: true), "iPad Pro (11 inch) (Wi-Fi)")
            XCTAssertEqual(list.displayName(for: "iPhone10,4", includeType: true), "iPhone 8")
        }

        func testRemoteEntryWinsOnConflict() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8), version: newerVersion)

            XCTAssertEqual(store.current.displayName(for: "iPhone10,3", includeType: true), "iPhone Renamed")
        }

        func testExtraFieldsAreAccepted() throws {
            let store = makeStore()
            let json = #"{"version": 2, "deviceTypes": {}, "devices": {"iPhone": [{"iPhone97,1": {"name": "97", "type": 5, "year": 2025}}]}}"#

            try store.apply(Data(json.utf8), version: newerVersion)

            XCTAssertEqual(store.current.displayName(for: "iPhone97,1", includeType: true), "iPhone 97")
        }

        func testInvalidListIsRejectedAndChangesNothing() throws {
            let store = makeStore()
            let before = store.current
            let invalid = [
                "not json",
                "[]",
                #"{"devices": {"iPhone": [{"iPhone99,1": {"name": "99"}}]}}"#,
                #"{"deviceTypes": {}, "devices": {"iPhone": [{"iPhone99,1": {"name": 99}}]}}"#,
                #"{"deviceTypes": {}, "devices": {"iPhone": [{"iPhone99,1": {"type": "Global"}}]}}"#,
                #"{"deviceTypes": {}, "devices": {"iPhone": [{"iPhone99,1": {"name": "99"}, "iPhone99,2": {"name": "99"}}]}}"#,
                #"{"deviceTypes": {}, "devices": {}}"#,
                #"{"deviceTypes": {}, "devices": {"iPhone": []}}"#,
            ]

            for json in invalid {
                XCTAssertThrowsError(try store.apply(Data(json.utf8), version: newerVersion), json)
            }
            XCTAssertEqual(store.current, before)
            XCTAssertEqual(store.version, bundledStore.version)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDirectory.path))
        }

        func testInvalidListKeepsPreviousRemoteList() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8), version: newerVersion)
            let before = store.current

            XCTAssertThrowsError(try store.apply(Data("not json".utf8), version: "2999-01-02"))
            XCTAssertThrowsError(try store.apply(Data(#"{"deviceTypes": {}, "devices": {}}"#.utf8), version: "2999-01-02"))

            XCTAssertEqual(store.current, before)
            XCTAssertEqual(store.version, newerVersion)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
            XCTAssertEqual(try Data(contentsOf: savedListURL(version: newerVersion)), Data(remoteJSON.utf8))
            XCTAssertEqual(makeStore().current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
        }

        func testCacheWriteFailureKeepsCurrentList() throws {
            let blocker = directory.appendingPathComponent("blocker")
            try Data().write(to: blocker)
            let store = makeStore(cacheDirectory: blocker)
            let before = store.current

            XCTAssertThrowsError(try store.apply(Data(remoteJSON.utf8), version: newerVersion))

            XCTAssertEqual(store.current, before)
            XCTAssertEqual(store.version, bundledStore.version)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "Unknown iPhone")
        }

        func testSecondRefreshReplacesFirst() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8), version: newerVersion)
            try store.apply(Data(#"{"deviceTypes": {}, "devices": {"iPhone": [{"iPhone98,1": {"name": "98"}}]}}"#.utf8), version: "2999-01-02")

            let list = store.current
            XCTAssertEqual(list.displayName(for: "iPhone98,1", includeType: false), "iPhone 98")
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: false), "Unknown iPhone")
            XCTAssertEqual(list.displayName(for: "iPhone10,3", includeType: false), "iPhone X")
            XCTAssertEqual(list.displayName(for: "AppleRing1,1", includeType: false), "AppleRing1,1")
            XCTAssertEqual(makeStore().current, list)
            XCTAssertFalse(FileManager.default.fileExists(atPath: savedListURL(version: newerVersion).path))
        }

        func testSavedListIsUsedOnNextLaunch() throws {
            try makeStore().apply(Data(remoteJSON.utf8), version: newerVersion)

            let store = makeStore()
            XCTAssertEqual(store.version, newerVersion)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
            XCTAssertEqual(store.current.displayName(for: "iPad8,1", includeType: false), "iPad Pro (11 inch)")
        }

        func testCorruptCacheFallsBackToBundled() throws {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

            for contents in ["not json", #"{"deviceTypes": {}, "devices": {}}"#] {
                try Data(contents.utf8).write(to: savedListURL(version: newerVersion))
                let store = makeStore()
                XCTAssertEqual(store.current, bundledList, contents)
                XCTAssertEqual(store.version, bundledStore.version, contents)
            }
        }

        func testBundledVersionAtOrAboveSavedIgnoresSavedCopy() throws {
            let bundledVersion = try XCTUnwrap(bundledStore.version)
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            for version in [bundledVersion, "2000-01-01"] {
                try Data(remoteJSON.utf8).write(to: savedListURL(version: version))
            }

            let store = makeStore()

            XCTAssertEqual(store.current, bundledList)
            XCTAssertEqual(store.version, bundledVersion)
        }

        func testRefreshDownloadsNewerVersion() throws {
            let store = makeStore()
            let server = try makeServer(versionFile: versionJSON(newerVersion), list: remoteJSON)

            XCTAssertNil(refresh(store, from: server))

            XCTAssertEqual(store.version, newerVersion)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
            XCTAssertEqual(try Data(contentsOf: savedListURL(version: newerVersion)), Data(remoteJSON.utf8))
        }

        func testRefreshSkipsDownloadWhenVersionIsNotNewer() throws {
            let bundledVersion = try XCTUnwrap(bundledStore.version)

            for version in [bundledVersion, "2000-01-01"] {
                let store = makeStore()
                let server = try makeServer(versionFile: versionJSON(version), list: nil)

                XCTAssertNil(refresh(store, from: server), version)

                XCTAssertEqual(store.current, bundledList, version)
                XCTAssertEqual(store.version, bundledVersion, version)
                XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDirectory.path), version)
            }
        }

        func testSavedVersionSurvivesFreshStore() {
            XCTAssertNil(try refresh(makeStore(), from: makeServer(versionFile: versionJSON(newerVersion), list: remoteJSON)))

            let store = makeStore()
            XCTAssertEqual(store.version, newerVersion)
            XCTAssertNil(try refresh(store, from: makeServer(versionFile: versionJSON(newerVersion), list: nil)))
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
        }

        func testInvalidVersionFileErrorsAndChangesNothing() throws {
            let invalid = [
                "not json",
                #"{"version": 20991231}"#,
                #"{"version": "2099-1-31"}"#,
                #"{"version": "../2099-01-31"}"#,
                #"{"name": "2099-01-31"}"#,
            ]

            for versionFile in invalid {
                let store = makeStore()
                let error = try refresh(store, from: makeServer(versionFile: versionFile, list: remoteJSON))

                XCTAssertEqual(error as? DeviceListError, .invalidVersion, versionFile)
                XCTAssertEqual(store.current, bundledList, versionFile)
                XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDirectory.path), versionFile)
            }

            let store = makeStore()
            XCTAssertNotNil(try refresh(store, from: makeServer(versionFile: nil, list: remoteJSON)))
            XCTAssertEqual(store.current, bundledList)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDirectory.path))
        }

        func testNewerVersionWithInvalidListChangesNothing() throws {
            let store = makeStore()

            XCTAssertNotNil(try refresh(store, from: makeServer(versionFile: versionJSON(newerVersion), list: "not json")))

            XCTAssertEqual(store.current, bundledList)
            XCTAssertEqual(store.version, bundledStore.version)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cacheDirectory.path))
        }

        func testMissingBundledVersionFailsRefreshButLookupWorks() throws {
            let store = DeviceListStore(bundledURL: bundledURL, bundledVersionURL: nil, cacheDirectory: cacheDirectory)

            XCTAssertEqual(store.current, bundledList)
            let error = try refresh(store, from: makeServer(versionFile: versionJSON(newerVersion), list: remoteJSON))
            XCTAssertEqual(error as? DeviceListError, .invalidVersion)
            XCTAssertEqual(store.current, bundledList)
        }

        func testRefreshReportsMissingFile() {
            let refreshed = expectation(description: "refreshed")

            UIDevice.refreshDeviceList(from: directory.appendingPathComponent("missing", isDirectory: true)) { error in
                XCTAssertNotNil(error)
                refreshed.fulfill()
            }

            wait(for: [refreshed], timeout: 5)
        }

        func testAsyncRefreshThrowsOnInvalidVersion() async throws {
            let server = try makeServer(versionFile: "not json", list: remoteJSON)

            do {
                try await UIDevice.refreshDeviceList(from: server)
                XCTFail("Expected an error")
            } catch {
                XCTAssertEqual(error as? DeviceListError, .invalidVersion)
            }
        }
    }

#endif
