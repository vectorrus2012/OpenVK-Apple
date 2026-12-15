#if !os(watchOS)
import SwiftUI
import CoreLocation
import MapKit

/// Открытие карты не запрашивает доступ. Запрашиваем одну позицию только по кнопке.
private final class LocationRequest: NSObject, CLLocationManagerDelegate, ObservableObject {
    @Published var point: CLLocation?
    @Published var note: String?
    @Published var waiting = false
    private let manager = CLLocationManager()

    func locate() {
        waiting = true
        note = nil
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: unavailable()
        default: manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waiting, manager.authorizationStatus != .notDetermined else { return }
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            unavailable()
        } else { manager.requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.horizontalAccuracy >= 0 else { unavailable(); return }
        waiting = false
        point = last
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { unavailable() }

    private func unavailable() {
        waiting = false
        note = "Геопозиция недоступна. Передвиньте карту или введите координаты вручную."
    }
}

struct LocationPicker: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var request = LocationRequest()
    @State private var region: MKCoordinateRegion
    @State private var lat = ""
    @State private var lon = ""
    @State private var manual = false
    let choose: (PostLocation) -> Void

    init(initial: PostLocation?, choose: @escaping (PostLocation) -> Void) {
        self.choose = choose
        _region = State(initialValue: MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: initial?.latitude ?? 55.75, longitude: initial?.longitude ?? 37.62),
            span: MKCoordinateSpan(latitudeDelta: initial == nil ? 0.6 : 0.02, longitudeDelta: initial == nil ? 0.6 : 0.02)))
    }

    private var selected: PostLocation? {
        if manual {
            func parse(_ raw: String) -> Double? {
                Double(raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
            }
            guard let x = parse(lat), let y = parse(lon) else { return nil }
            return PostLocation(x, y)
        }
        let x = (region.center.latitude * 1000000).rounded() / 1000000
        let y = (region.center.longitude * 1000000).rounded() / 1000000
        return PostLocation(x, y)
    }

    var body: some View {
        SocialSheet {
            VStack(spacing: 12) {
                if manual {
                    TextField("Широта от −90 до 90", text: $lat).textFieldStyle(.roundedBorder)
                    TextField("Долгота от −180 до 180", text: $lon).textFieldStyle(.roundedBorder)
                    Spacer()
                } else {
                    map
                        .overlay {
                            Image(systemName: "mappin.circle.fill").font(.title).foregroundStyle(.white, .red)
                                .shadow(radius: 3).allowsHitTesting(false)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("Передвиньте карту под меткой").font(.caption)
                }
                Text(selected?.coordinates ?? "Проверьте координаты").monospacedDigit().font(.callout)
                if let note = request.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Button { request.locate() } label: { Label("Где я", systemImage: "location") }
                        .disabled(request.waiting)
                    Spacer()
                    Button(manual ? "На карте" : "Ввести вручную") {
                        if manual, let selected { center(selected.latitude, selected.longitude) }
                        else if !manual { lat = ""; lon = "" }
                        manual.toggle()
                    }
                }
                Text("Координаты станут видны тем, кто может прочитать запись.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Геометка")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Прикрепить") {
                        if let selected { choose(selected); dismiss() }
                    }.disabled(selected == nil || request.waiting)
                }
            }
            .onReceive(request.$point) { location in
                guard let location else { return }
                manual = false
                center(location.coordinate.latitude, location.coordinate.longitude)
            }
        }
    }

    #if os(macOS)
    @State private var camera = MapCameraPosition.automatic
    #endif

    @ViewBuilder private var map: some View {
        #if os(macOS)
        Map(position: $camera, interactionModes: [.zoom, .pan]) {}
            .onAppear { camera = .region(region) }
            .onMapCameraChange(frequency: .continuous) { change in region = change.region }
        #else
        // Этот инициализатор поддерживает минимальную версию iOS 15.5.
        Map(coordinateRegion: $region, interactionModes: [.zoom, .pan])
        #endif
    }

    private func center(_ x: Double, _ y: Double) {
        region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: x, longitude: y),
                                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))
        #if os(macOS)
        camera = .region(region)
        #endif
    }
}
#endif
