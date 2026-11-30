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

import Foundation

enum DeviceListError: Error {
    case invalidFormat
    case noDevices
    case invalidVersion
}

struct DeviceList: Equatable {
    static let empty = DeviceList(deviceTypes: [:], devices: [:])

    var deviceTypes: [String: String]
    var devices: [String: [String: Device]]

    struct Device: Equatable {
        var name: String
        var type: String?
    }

    func merging(_ other: DeviceList) -> DeviceList {
        DeviceList(deviceTypes: deviceTypes.merging(other.deviceTypes) { $1 },
                   devices: devices.merging(other.devices) { $0.merging($1) { $1 } })
    }

    func displayName(for device: String, includeType: Bool) -> String {
        // Several device type keys start with "Mac", including one that is just "Mac", so the longest match wins.
        let filteredDeviceTypes = deviceTypes.filter { device.hasPrefix($0.key) }
        guard let prefix = filteredDeviceTypes.keys.max(by: { $1.count > $0.count }),
              let deviceName = filteredDeviceTypes[prefix]
        else { return device }

        guard let info = devices[prefix]?[device]
        else { return "Unknown \(deviceName)" }

        if includeType, let type = info.type {
            return "\(deviceName) \(info.name) (\(type))"
        }
        return "\(deviceName) \(info.name)"
    }
}

extension DeviceList {
    init(data: Data) throws {
        guard let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let deviceTypes = json["deviceTypes"] as? [String: String],
              let devices = json["devices"] as? [String: [[String: [String: Any]]]]
        else { throw DeviceListError.invalidFormat }

        var groups: [String: [String: Device]] = [:]
        for (prefix, entries) in devices {
            var group: [String: Device] = [:]
            for entry in entries {
                guard entry.count == 1, let device = entry.first, let name = device.value["name"] as? String
                else { throw DeviceListError.invalidFormat }
                group[device.key] = Device(name: name, type: device.value["type"] as? String)
            }
            groups[prefix] = group
        }

        guard groups.values.contains(where: { !$0.isEmpty })
        else { throw DeviceListError.noDevices }

        self.init(deviceTypes: deviceTypes, devices: groups)
    }
}

final class DeviceListStore {
    static let shared = DeviceListStore(bundledURL: Bundle.uiDeviceDisplayName.url(forResource: "devices", withExtension: "json"),
                                        bundledVersionURL: Bundle.uiDeviceDisplayName.url(forResource: "devices-version", withExtension: "json"),
                                        cacheDirectory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                                            .appendingPathComponent("UIDevice-DisplayName", isDirectory: true))

    private struct State {
        var bundled: DeviceList
        var current: DeviceList
        var version: String?
    }

    private let bundledURL: URL?
    private let bundledVersionURL: URL?
    private let cacheDirectory: URL?
    private let stateLock = NSLock()
    private var state: State?

    init(bundledURL: URL?, bundledVersionURL: URL?, cacheDirectory: URL?) {
        self.bundledURL = bundledURL
        self.bundledVersionURL = bundledVersionURL
        self.cacheDirectory = cacheDirectory
    }

    var current: DeviceList {
        stateLock.lock()
        defer { stateLock.unlock() }
        return loadedState().current
    }

    var version: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return loadedState().version
    }

    func refresh(from baseURL: URL, completion: ((Error?) -> Void)?) {
        guard version != nil
        else {
            completion?(DeviceListError.invalidVersion)
            return
        }

        Self.fetch(baseURL.appendingPathComponent("devices-version.json")) { result in
            let remoteVersion: String
            do {
                remoteVersion = try Self.parseVersion(result.get())
            } catch {
                completion?(error)
                return
            }

            guard Self.isVersion(remoteVersion, newerThan: self.version)
            else {
                completion?(nil)
                return
            }

            Self.fetch(baseURL.appendingPathComponent("devices.json")) { result in
                do {
                    try self.apply(result.get(), version: remoteVersion)
                    completion?(nil)
                } catch {
                    completion?(error)
                }
            }
        }
    }

    func apply(_ data: Data, version: String) throws {
        let remote = try DeviceList(data: data)

        stateLock.lock()
        defer { stateLock.unlock() }

        var state = loadedState()
        guard Self.isVersion(version, newerThan: state.version)
        else { return }

        if let cacheDirectory {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try data.write(to: Self.savedListURL(in: cacheDirectory, version: version), options: .atomic)
            // Leftover older copies are harmless because launch loads only the newest one.
            for oldVersion in Self.savedVersions(in: cacheDirectory) where oldVersion != version {
                try? FileManager.default.removeItem(at: Self.savedListURL(in: cacheDirectory, version: oldVersion))
            }
        }

        state.current = state.bundled.merging(remote)
        state.version = version
        self.state = state
    }

    private func loadedState() -> State {
        if let state {
            return state
        }

        let bundled = Self.load(bundledURL) ?? .empty
        let bundledVersion = bundledVersionURL.flatMap { try? Self.parseVersion(Data(contentsOf: $0)) }
        var state = State(bundled: bundled, current: bundled, version: bundledVersion)

        if let cacheDirectory {
            for savedVersion in Self.savedVersions(in: cacheDirectory).sorted(by: >) {
                guard Self.isVersion(savedVersion, newerThan: bundledVersion)
                else { break }

                if let saved = Self.load(Self.savedListURL(in: cacheDirectory, version: savedVersion)) {
                    state.current = bundled.merging(saved)
                    state.version = savedVersion
                    break
                }
            }
        }

        self.state = state
        return state
    }

    private static func fetch(_ url: URL, completion: @escaping (Result<Data, Error>) -> Void) {
        URLSession.shared.dataTask(with: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)) { data, response, error in
            if let error {
                completion(.failure(error))
            } else if let response = response as? HTTPURLResponse, !(200 ..< 300).contains(response.statusCode) {
                completion(.failure(URLError(.badServerResponse)))
            } else {
                completion(.success(data ?? Data()))
            }
        }.resume()
    }

    private static func parseVersion(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let version = json["version"] as? String,
              isValidVersion(version)
        else { throw DeviceListError.invalidVersion }
        return version
    }

    private static func isValidVersion(_ version: String) -> Bool {
        version.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
    }

    private static func isVersion(_ version: String, newerThan current: String?) -> Bool {
        current.map { version > $0 } ?? true
    }

    private static func savedListURL(in directory: URL, version: String) -> URL {
        directory.appendingPathComponent("devices-\(version).json")
    }

    private static func savedVersions(in directory: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            guard name.hasPrefix("devices-"), name.hasSuffix(".json")
            else { return nil }
            let version = String(name.dropFirst("devices-".count).dropLast(".json".count))
            return isValidVersion(version) ? version : nil
        }
    }

    private static func load(_ url: URL?) -> DeviceList? {
        guard let url, let data = try? Data(contentsOf: url)
        else { return nil }

        do {
            return try DeviceList(data: data)
        } catch {
            print("Unable to load devices from \(url.lastPathComponent)", error)
            return nil
        }
    }
}
