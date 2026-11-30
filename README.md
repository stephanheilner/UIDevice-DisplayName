# UIDevice-DisplayName

`displayName()`
Returns a friendly name for an iOS device, leaving out the specific type information (i.e. "iPhone X")


`displayName(includeType: true)`
Returns a friendly name for an iOS device, which also includes the device type (i.e. "iPhone X (GSM)")

## License

UIDevice-DisplayName is available under the MIT license. See the LICENSE file for more info.


## Privacy Manifest

* This package collects & reports the name of the device model. It does not collect the device id or any user-specific data.

## Usage

```swift
NSLog("Device Display Name: %@", UIDevice.current.displayName())

NSLog("Device Display Name With Type: %@", UIDevice.current.displayName(includeType: true))
```

## Updating the device list without an app update

The package bundles a device list, so devices released after your build show as "Unknown". To pick up new devices, call `refreshDeviceList` at launch. It checks `devices-version.json` at `UIDevice.deviceListBaseURL` and downloads `devices.json` only when that version is newer than the list in use. A new list takes effect at once and is saved to the Caches directory for later launches. Nothing touches the network unless you call it.

```swift
func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    UIDevice.refreshDeviceList()
    return true
}
```

On iOS 13 and later, you can await it instead:

```swift
try await UIDevice.refreshDeviceList()
```

If a download fails or a file is invalid, the current list stays in use. To host your own copy, serve `devices.json` and `devices-version.json` from one folder with `Cache-Control: no-cache` or `must-revalidate`, and pass the folder's URL with `refreshDeviceList(from:)`.

To add devices, edit `Sources/UIDevice-DisplayName/Resources/devices.json`, set `version` in `devices-version.json` to today's date, set `sha256` to the output of `shasum -a 256 Sources/UIDevice-DisplayName/Resources/devices.json`, and deploy. The test suite fails if `sha256` doesn't match the list.
