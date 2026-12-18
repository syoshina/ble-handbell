import CoreBluetooth
import CoreLocation
import Foundation

@MainActor
protocol SignalProvider: AnyObject {
    var onReading: ((Int) -> Void)? { get set }
    var onStatus: ((SignalStatus) -> Void)? { get set }
    func start()
    func stop()
}

enum SignalStatus: Equatable {
    case waiting, permission, locationDenied, bluetoothDenied, bluetoothOff, unsupported, available, ambiguous
    case failure(String)

    var label: String {
        switch self {
        case .waiting: return "ビーコンを探索中"
        case .permission: return "権限の許可を待っています"
        case .locationDenied: return "設定で位置情報サービスとアプリの利用権限を確認してください"
        case .bluetoothDenied: return "設定でアプリのBluetooth利用を許可してください"
        case .bluetoothOff: return "設定でBluetoothをオンにしてください"
        case .unsupported: return "この端末はiBeacon測定に対応していません"
        case .available: return "RSSI受信中"
        case .ambiguous: return "同一識別子のビーコンを複数検出しました"
        case .failure(let message): return message
        }
    }
}

@MainActor
final class BLESignalProvider: NSObject, SignalProvider,
    @preconcurrency CLLocationManagerDelegate, @preconcurrency CBCentralManagerDelegate {
    var onReading: ((Int) -> Void)?
    var onStatus: ((SignalStatus) -> Void)?
    private let location = CLLocationManager()
    private let constraint: CLBeaconIdentityConstraint
    private let identity: BeaconIdentity
    private var bluetooth: CBCentralManager?
    private var active = false
    private var ranging = false
    private var requestedLocation = false

    init(identity: BeaconIdentity) {
        self.identity = identity
        constraint = CLBeaconIdentityConstraint(uuid: identity.uuid, major: identity.major, minor: identity.minor)
        super.init()
        location.delegate = self
    }

    func start() {
        active = true
        refresh()
    }

    func stop() {
        active = false
        stopRanging()
        bluetooth?.delegate = nil
        bluetooth = nil
    }

    private func stopRanging() {
        guard ranging else { return }
        ranging = false
        location.stopRangingBeacons(satisfying: constraint)
    }

    private func refresh() {
        guard active else { return }
        guard CLLocationManager.isRangingAvailable() else { return block(.unsupported) }

        switch location.authorizationStatus {
        case .notDetermined:
            block(.permission)
            if !requestedLocation {
                requestedLocation = true
                location.requestWhenInUseAuthorization()
            }
            return
        case .authorizedAlways, .authorizedWhenInUse: break
        case .denied, .restricted: return block(.locationDenied)
        @unknown default: return block(.locationDenied)
        }

        if bluetooth == nil {
            bluetooth = CBCentralManager(delegate: self, queue: .main,
                                         options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        switch bluetooth?.state {
        case .poweredOn: break
        case .poweredOff: return block(.bluetoothOff)
        case .unauthorized: return block(.bluetoothDenied)
        case .unsupported: return block(.unsupported)
        default: return block(.permission)
        }

        guard !ranging else { return }
        ranging = true
        onStatus?(.waiting)
        location.startRangingBeacons(satisfying: constraint)
    }

    private func block(_ status: SignalStatus) {
        stopRanging()
        onStatus?(status)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) { refresh() }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { refresh() }

    func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon],
                         satisfying constraint: CLBeaconIdentityConstraint) {
        guard active, ranging, constraint == self.constraint else { return }
        let matches = beacons.filter {
            $0.uuid == identity.uuid && $0.major.uint16Value == identity.major
                && $0.minor.uint16Value == identity.minor
        }
        guard matches.count <= 1 else {
            onStatus?(.ambiguous)
            return
        }
        guard let beacon = matches.first, (-127 ... -1).contains(beacon.rssi) else {
            onStatus?(.waiting)
            return
        }
        onReading?(beacon.rssi)
    }

    func locationManager(_ manager: CLLocationManager, didFailRangingFor constraint: CLBeaconIdentityConstraint,
                         error: Error) {
        guard active, ranging, constraint == self.constraint else { return }
        block(.failure("測定エラー。測定を停止してから再開してください。"))
    }
}

@MainActor
final class MockSignalProvider: SignalProvider {
    var onReading: ((Int) -> Void)?
    var onStatus: ((SignalStatus) -> Void)?
    var rssi: Int
    private var task: Task<Void, Never>?

    init(rssi: Int) { self.rssi = rssi }

    func start() {
        stop()
        onReading?(rssi)
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.onReading?(self.rssi)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
