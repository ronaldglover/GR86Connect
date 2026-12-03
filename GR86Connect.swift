import SwiftUI
import CoreBluetooth
import CoreLocation
import MapKit
import LocalAuthentication

@main struct GR86ConnectApp: App {
    var body: some Scene { WindowGroup { Dashboard() } }
}

final class Nearby: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var message = "Bluetooth initializing"
    @Published var devices: [UUID: String] = [:]
    private var central: CBCentralManager!
    override init() { super.init(); central = CBCentralManager(delegate: self, queue: nil) }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        message = central.state == .poweredOn ? "Ready to scan" : "Bluetooth unavailable or permission needed"
    }
    func scan() {
        guard central.state == .poweredOn else { return }
        devices.removeAll(); central.scanForPeripherals(withServices: nil, options: nil)
        message = "Scanning nearby Bluetooth devices…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.central.stopScan(); self?.message = "Scan finished. Vehicle interface not configured."
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        devices[peripheral.identifier] = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "Unnamed device"
    }
}

struct Parking: Codable { let latitude: Double; let longitude: Double; let date: Date; let accuracy: Double }
final class ParkingStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var spot: Parking?
    @Published var message = "Save your location while parked next to the car."
    private let manager = CLLocationManager()
    private var pending = false
    override init() {
        super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyBest
        if let data = UserDefaults.standard.data(forKey: "parking") { spot = try? JSONDecoder().decode(Parking.self, from: data) }
    }
    func save() {
        pending = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        default: pending = false; message = "Enable Location in Settings."
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard pending else { return }
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways { manager.requestLocation() }
        else if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted { pending = false; message = "Location permission unavailable." }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        pending = false
        guard let loc = locations.last, loc.horizontalAccuracy >= 0, abs(loc.timestamp.timeIntervalSinceNow) < 30 else { message = "No recent location fix. Try again."; return }
        let value = Parking(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude, date: loc.timestamp, accuracy: loc.horizontalAccuracy)
        spot = value; if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: "parking") }; message = "Parking location saved on this iPhone."
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { pending = false; message = error.localizedDescription }
    func clear() { spot = nil; UserDefaults.standard.removeObject(forKey: "parking"); message = "Parking location removed." }
}

struct Dashboard: View {
    @StateObject private var nearby = Nearby()
    @StateObject private var parking = ParkingStore()
    @State private var authenticated = false
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("GR86").font(.system(size: 64, weight: .black, design: .rounded)).italic()
                    Text("2022  /  PREMIUM  /  STEEL").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Image(systemName: "car.side.fill").resizable().scaledToFit().frame(height: 90).frame(maxWidth: .infinity).foregroundStyle(.gray)
                    GroupBox("Vehicle controls") {
                        HStack { Label("Lock", systemImage: "lock.fill").frame(maxWidth: .infinity); Label("Unlock", systemImage: "lock.open.fill").frame(maxWidth: .infinity) }.foregroundStyle(.secondary).padding(.vertical, 12)
                        Text("Unavailable: authenticated vehicle adapter not configured. Door status unknown.").font(.caption).foregroundStyle(.secondary)
                    }
                    GroupBox("Bluetooth") {
                        Text(nearby.message).font(.subheadline)
                        Button("Scan nearby devices") { nearby.scan() }.buttonStyle(.borderedProminent)
                        ForEach(nearby.devices.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { key in Text(nearby.devices[key] ?? "Device").font(.caption) }
                    }
                    GroupBox("Last parked location") {
                        if let spot = parking.spot {
                            let coordinate = CLLocationCoordinate2D(latitude: spot.latitude, longitude: spot.longitude)
                            Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 500, longitudinalMeters: 500))) { Marker("Saved parking", coordinate: coordinate) }.frame(height: 200).clipShape(RoundedRectangle(cornerRadius: 12)).id(spot.date)
                            Text(spot.date.formatted() + " • ±\(Int(spot.accuracy)) m").font(.caption)
                            Button("Directions in Apple Maps") { let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate)); item.name = "GR86 saved parking"; item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking]) }
                            Button("Remove saved location", role: .destructive) { parking.clear() }
                        }
                        Text(parking.message).font(.caption)
                        Button("Save parking location") { parking.save() }.buttonStyle(.borderedProminent)
                    }
                    Text("Local only • No Toyota account • No cloud service").font(.caption).foregroundStyle(.secondary)
                }.padding()
            }.navigationTitle("GR86 Connect").navigationBarTitleDisplayMode(.inline)
            .overlay { if !authenticated { ZStack { Color.black.ignoresSafeArea(); VStack(spacing: 24) { Image(systemName: "lock.shield").font(.system(size: 48)); Text("GR86 Connect").font(.title.bold()); Button("Authenticate") { authenticate() }.buttonStyle(.borderedProminent) } }.foregroundStyle(.white) } }
        }.preferredColorScheme(.dark).onChange(of: phase) { _, newPhase in if newPhase == .background { authenticated = false } }
    }
    private func authenticate() {
        let context = LAContext(); var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open your GR86 dashboard") { ok, _ in DispatchQueue.main.async { authenticated = ok } }
    }
}
