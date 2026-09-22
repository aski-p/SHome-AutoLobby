import SwiftUI
import CoreBluetooth

@main struct AutoLobbyApp: App { var body: some Scene { WindowGroup { ContentView() } } }

struct ContentView: View {
 @StateObject private var ble = LobbyObserver()
 var body: some View {
  NavigationStack {
   Form {
    Section("등록된 로비폰") {
     TextField("6,0104,0125,1,UUID", text:$ble.registration).textInputAutocapitalization(.never)
     Button("로비폰 저장"){ ble.save() }
     if !ble.targetUUID.isEmpty { Text("Service: \(ble.targetUUID)").font(.caption) }
    }
    Section("관찰 모드") {
     Toggle("광고 패킷 관찰",isOn:$ble.observing).onChange(of:ble.observing){_,on in on ? ble.startObserve() : ble.stop()}
     Text(ble.status)
     Text("공식 앱으로 문을 열기 전 관찰을 켜고, 문이 열린 뒤 로그를 캡처하세요. 이 모드는 로비폰에 연결하거나 데이터를 쓰지 않습니다.").font(.caption).foregroundStyle(.secondary)
     Button("로그 지우기"){ ble.logs.removeAll() }
    }
    Section("관찰 로그") {
     ForEach(ble.logs,id:\.self){ Text($0).font(.caption.monospaced()).textSelection(.enabled) }
    }
   }.navigationTitle("AutoLobby Observer")
  }
 }
}

final class LobbyObserver:NSObject,ObservableObject,CBCentralManagerDelegate {
 private let key="AutoLobby.registration"
 @Published var registration:String
 @Published var targetUUID=""
 @Published var observing=false
 @Published var status="대기 중"
 @Published var logs:[String]=[]
 private var central:CBCentralManager?
 private var lastSignature=""
 private var lastLog=Date.distantPast

 override init(){
  registration=UserDefaults.standard.string(forKey:key) ?? "6,0104,0125,1,53445348-4F4D-4549-4F54-0016B724FA7B"
  super.init(); parse()
 }
 func save(){ registration=registration.trimmingCharacters(in:.whitespacesAndNewlines); UserDefaults.standard.set(registration,forKey:key); parse(); status="저장 완료" }
 func parse(){ let p=registration.split(separator:",",omittingEmptySubsequences:false).map(String.init); targetUUID=p.count>=5 ? p[4].trimmingCharacters(in:.whitespacesAndNewlines).uppercased() : "" }
 func ensure(){ if central==nil { central=CBCentralManager(delegate:self,queue:.main) } }
 func startObserve(){ ensure(); guard let c=central else{return}; if c.state == .poweredOn { scan() } else { status="Bluetooth 준비 중…" } }
 func scan(){ guard let c=central else{return}; logs.removeAll(); status="관찰 중 · 공식 sHomeLobby로 정상 문열림을 실행하세요"; c.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:true]) }
 func stop(){ central?.stopScan(); status="관찰 중지" }
 func centralManagerDidUpdateState(_ central:CBCentralManager){ if central.state == .poweredOn && observing { scan() } else if central.state == .unauthorized { status="Bluetooth 권한 필요" } }
 func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi RSSI:NSNumber){
  let svcs=(advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map{$0.uuidString.uppercased()} ?? []
  let name=p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
  let isTarget=svcs.contains(targetUUID) || name.lowercased().contains("sdslobby")
  guard isTarget else{return}
  let mfg=(advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)?.hex ?? "-"
  let svcData=(advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID:Data])?.map{"\($0.key.uuidString)=\($0.value.hex)"}.sorted().joined(separator:";") ?? "-"
  let connectable=(advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? false
  let signature="rssi=\(RSSI)|mfg=\(mfg)|svc=\(svcData)|con=\(connectable)"
  let now=Date()
  guard signature != lastSignature || now.timeIntervalSince(lastLog)>2 else{return}
  lastSignature=signature; lastLog=now
  let f=DateFormatter(); f.dateFormat="HH:mm:ss.SSS"
  let line="\(f.string(from:now)) SDSLobby RSSI=\(RSSI) CONNECT=\(connectable) MFG=\(mfg) SERVICE_DATA=\(svcData)"
  logs.insert(line,at:0); if logs.count>100 { logs.removeLast() }
 }
}
extension Data { var hex:String { map{String(format:"%02X",$0)}.joined() } }
