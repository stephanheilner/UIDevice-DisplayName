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
                                        cacheURL: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                                            .appendingPathComponent("UIDevice-DisplayName", isDirectory: true)
                                            .appendingPathComponent("devices.json"))

    private let bundledURL: URL?
    private let cacheURL: URL?
    private let stateLock = NSLock()
    private var state: (bundled: DeviceList, current: DeviceList)?

    init(bundledURL: URL?, cacheURL: URL?) {
        self.bundledURL = bundledURL
        self.cacheURL = cacheURL
    }

    var current: DeviceList {
        stateLock.lock()
        defer { stateLock.unlock() }
        return loadedState().current
    }

    func refresh(from url: URL, completion: ((Error?) -> Void)?) {
        URLSession.shared.dataTask(with: url) { data, response, error in
            if let error {
                completion?(error)
            } else if let response = response as? HTTPURLResponse, !(200 ..< 300).contains(response.statusCode) {
                completion?(URLError(.badServerResponse))
            } else {
                do {
                    try self.apply(data ?? Data())
                    completion?(nil)
                } catch {
                    completion?(error)
                }
            }
        }.resume()
    }

    func apply(_ data: Data) throws {
        let remote = try DeviceList(data: data)

        stateLock.lock()
        defer { stateLock.unlock() }

        let bundled = loadedState().bundled
        if let cacheURL {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
        }
        state = (bundled, bundled.merging(remote))
    }

    private func loadedState() -> (bundled: DeviceList, current: DeviceList) {
        if let state {
            return state
        }

        let bundled = Self.load(bundledURL) ?? .empty
        let current = Self.load(cacheURL).map { bundled.merging($0) } ?? bundled
        state = (bundled, current)
        return (bundled, current)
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
