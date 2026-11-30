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

        private var directory: URL!
        private var cacheURL: URL {
            directory.appendingPathComponent("Caches/devices.json")
        }

        override func setUpWithError() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        override func tearDownWithError() throws {
            try FileManager.default.removeItem(at: directory)
        }

        private func makeStore(cacheURL: URL? = nil) -> DeviceListStore {
            DeviceListStore(bundledURL: Bundle.uiDeviceDisplayName.url(forResource: "devices", withExtension: "json"), cacheURL: cacheURL ?? self.cacheURL)
        }

        private var bundledList: DeviceList {
            DeviceListStore(bundledURL: Bundle.uiDeviceDisplayName.url(forResource: "devices", withExtension: "json"), cacheURL: nil).current
        }

        func testBundledDevicesResolve() {
            let list = makeStore().current
            XCTAssertEqual(list.displayName(for: "iPhone10,3", includeType: true), "iPhone X")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: true), "iPad Pro (11 inch) (Wi-Fi)")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: false), "iPad Pro (11 inch)")
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: true), "Unknown iPhone")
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
            try store.apply(Data(remoteJSON.utf8))

            let list = store.current
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: true), "iPhone 99 (Global)")
            XCTAssertEqual(list.displayName(for: "AppleRing1,1", includeType: true), "Apple Ring (1st generation)")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: true), "iPad Pro (11 inch) (Wi-Fi)")
            XCTAssertEqual(list.displayName(for: "iPhone10,4", includeType: true), "iPhone 8")
        }

        func testRemoteEntryWinsOnConflict() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8))

            XCTAssertEqual(store.current.displayName(for: "iPhone10,3", includeType: true), "iPhone Renamed")
        }

        func testExtraFieldsAreAccepted() throws {
            let store = makeStore()
            let json = #"{"version": 2, "deviceTypes": {}, "devices": {"iPhone": [{"iPhone97,1": {"name": "97", "type": 5, "year": 2025}}]}}"#

            try store.apply(Data(json.utf8))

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
                XCTAssertThrowsError(try store.apply(Data(json.utf8)), json)
            }
            XCTAssertEqual(store.current, before)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))
        }

        func testInvalidListKeepsPreviousRemoteList() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8))
            let before = store.current

            XCTAssertThrowsError(try store.apply(Data("not json".utf8)))
            XCTAssertThrowsError(try store.apply(Data(#"{"deviceTypes": {}, "devices": {}}"#.utf8)))

            XCTAssertEqual(store.current, before)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
            XCTAssertEqual(try Data(contentsOf: cacheURL), Data(remoteJSON.utf8))
            XCTAssertEqual(makeStore().current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
        }

        func testCacheWriteFailureKeepsCurrentList() throws {
            let blocker = directory.appendingPathComponent("blocker")
            try Data().write(to: blocker)
            let store = makeStore(cacheURL: blocker.appendingPathComponent("devices.json"))
            let before = store.current

            XCTAssertThrowsError(try store.apply(Data(remoteJSON.utf8)))

            XCTAssertEqual(store.current, before)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "Unknown iPhone")
        }

        func testSecondRefreshReplacesFirst() throws {
            let store = makeStore()
            try store.apply(Data(remoteJSON.utf8))
            try store.apply(Data(#"{"deviceTypes": {}, "devices": {"iPhone": [{"iPhone98,1": {"name": "98"}}]}}"#.utf8))

            let list = store.current
            XCTAssertEqual(list.displayName(for: "iPhone98,1", includeType: false), "iPhone 98")
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: false), "Unknown iPhone")
            XCTAssertEqual(list.displayName(for: "iPhone10,3", includeType: false), "iPhone X")
            XCTAssertEqual(list.displayName(for: "AppleRing1,1", includeType: false), "AppleRing1,1")
            XCTAssertEqual(makeStore().current, list)
        }

        func testSavedListIsUsedOnNextLaunch() throws {
            try makeStore().apply(Data(remoteJSON.utf8))

            let list = makeStore().current
            XCTAssertEqual(list.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
            XCTAssertEqual(list.displayName(for: "iPad8,1", includeType: false), "iPad Pro (11 inch)")
        }

        func testCorruptCacheFallsBackToBundled() throws {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            for contents in ["not json", #"{"deviceTypes": {}, "devices": {}}"#] {
                try Data(contents.utf8).write(to: cacheURL)
                XCTAssertEqual(makeStore().current, bundledList, contents)
            }
        }

        func testRefreshFromFileURL() throws {
            let remoteURL = directory.appendingPathComponent("remote.json")
            try Data(remoteJSON.utf8).write(to: remoteURL)
            let store = makeStore()
            let refreshed = expectation(description: "refreshed")

            store.refresh(from: remoteURL) { error in
                XCTAssertNil(error)
                refreshed.fulfill()
            }

            wait(for: [refreshed], timeout: 5)
            XCTAssertEqual(store.current.displayName(for: "iPhone99,1", includeType: false), "iPhone 99")
            XCTAssertEqual(try Data(contentsOf: cacheURL), Data(remoteJSON.utf8))
        }

        func testRefreshReportsMissingFile() {
            let refreshed = expectation(description: "refreshed")

            UIDevice.refreshDeviceList(from: directory.appendingPathComponent("missing.json")) { error in
                XCTAssertNotNil(error)
                refreshed.fulfill()
            }

            wait(for: [refreshed], timeout: 5)
        }

        func testAsyncRefreshThrowsOnInvalidList() async throws {
            let remoteURL = directory.appendingPathComponent("remote.json")
            try Data(#"{"deviceTypes": {}, "devices": {}}"#.utf8).write(to: remoteURL)

            do {
                try await UIDevice.refreshDeviceList(from: remoteURL)
                XCTFail("Expected an error")
            } catch {
                XCTAssertTrue(error is DeviceListError, "\(error)")
            }
        }
    }

#endif
