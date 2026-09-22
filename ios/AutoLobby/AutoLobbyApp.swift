import SwiftUI
import CoreBluetooth

@main struct AutoLobbyApp:App { var body:some Scene { WindowGroup { ContentView() } } }

struct ContentView:View {
 @StateObject private var ble=LobbyProbe()
 var body:some View {
  NavigationStack {
   Form {
    Section("로비폰") {
     TextField("QR 등록값",text:$ble.registration).textInputAutocapitalization(.never)
     Button("저장"){ble.save()}
     Text(ble.targetUUID).font(.caption)
    }
    Section("GATT 확인") {
     Toggle("진단 연결",isOn:$ble.running).onChange(of:ble.running){_,v in v ? ble.start() : ble.stop()}
     Text(ble.status)
     Text("읽기/알림/descriptor와 characteristic 속성만 확인합니다. 문열림 데이터는 전송하지 않습니다.").font(.caption).foregroundStyle(.secondary)
     Button("현재 값 다시 읽기"){ble.readAgain()}
     Button("로그 지우기"){ble.logs=[]}
    }
    Section("로그") { ForEach(ble.logs,id:\.self){Text($0).font(.caption.monospaced()).textSelection(.enabled)} }
   }.navigationTitle("AutoLobby GATT Probe")
  }
 }
}

final class LobbyProbe:NSObject,ObservableObject,CBCentralManagerDelegate,CBPeripheralDelegate {
 @Published var registration:String
 @Published var targetUUID=""
 @Published var running=false
 @Published var status="대기 중"
 @Published var logs:[String]=[]
 private var central:CBCentralManager?
 private var target:CBPeripheral?
 private var chars:[CBCharacteristic]=[]
 private let key="AutoLobby.registration"

 override init(){ registration=UserDefaults.standard.string(forKey:key) ?? "6,0104,0125,1,53445348-4F4D-4549-4F54-0016B724FA7B"; super.init(); parse() }
 func save(){UserDefaults.standard.set(registration,forKey:key);parse();status="저장 완료"}
 func parse(){let p=registration.split(separator:",",omittingEmptySubsequences:false).map(String.init);targetUUID=p.count>=5 ? p[4].trimmingCharacters(in:.whitespacesAndNewlines).uppercased():""}
 func stamp(_ x:String){let f=DateFormatter();f.dateFormat="HH:mm:ss.SSS";logs.insert("\(f.string(from:Date())) \(x)",at:0);if logs.count>150{logs.removeLast()}}
 func start(){ if central==nil{central=CBCentralManager(delegate:self,queue:.main)}; if central?.state == .poweredOn{scan()}else{status="Bluetooth 준비 중…"}}
 func scan(){status="SDSLobby 검색 중";central?.scanForPeripherals(withServices:nil,options:[CBCentralManagerScanOptionAllowDuplicatesKey:false])}
 func stop(){central?.stopScan();if let t=target{central?.cancelPeripheralConnection(t)};target=nil;chars=[];status="중지"}
 func centralManagerDidUpdateState(_ c:CBCentralManager){if c.state == .poweredOn && running{scan()}else if c.state == .unauthorized{status="Bluetooth 권한 필요"}}
 func centralManager(_ c:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi:NSNumber){
  let svcs=(advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map{$0.uuidString.uppercased()} ?? []
  let name=p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
  guard svcs.contains(targetUUID) || name.lowercased().contains("sdslobby") else{return}
  stamp("FOUND \(name) RSSI=\(rssi) services=\(svcs.joined(separator:","))")
  target=p;p.delegate=self;c.stopScan();status="연결 중";c.connect(p)
 }
 func centralManager(_ c:CBCentralManager,didConnect p:CBPeripheral){stamp("CONNECTED id=\(p.identifier.uuidString)");status="서비스 조회";p.discoverServices(nil)}
 func centralManager(_ c:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?){stamp("DISCONNECTED \(error?.localizedDescription ?? "-")");target=nil;chars=[];if running{scan()}}
 func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?){
  if let e=error{stamp("SERVICE ERROR \(e.localizedDescription)");return}
  for s in p.services ?? []{stamp("SERVICE \(s.uuid.uuidString)");p.discoverCharacteristics(nil,for:s)}
 }
 func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?){
  for c in s.characteristics ?? []{
   chars.append(c)
   stamp("CHAR \(c.uuid.uuidString) props=\(c.properties.rawValue) read=\(c.properties.contains(.read)) write=\(c.properties.contains(.write)) writeNoRsp=\(c.properties.contains(.writeWithoutResponse)) notify=\(c.properties.contains(.notify)) indicate=\(c.properties.contains(.indicate))")
   if c.properties.contains(.read){p.readValue(for:c)}
   if c.properties.contains(.notify) || c.properties.contains(.indicate){p.setNotifyValue(true,for:c)}
   p.discoverDescriptors(for:c)
  }
  status="GATT 확인 중 · 공식 앱과 동시 연결은 제한될 수 있음"
 }
 func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?){if let e=error{stamp("READ ERROR \(c.uuid.uuidString) \(e.localizedDescription)");return};let h=c.value?.hex ?? "-";stamp("VALUE \(c.uuid.uuidString)=\(h)")}
 func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?){stamp("NOTIFY \(c.uuid.uuidString) active=\(c.isNotifying) err=\(error?.localizedDescription ?? "-")")}
 func peripheral(_ p:CBPeripheral,didDiscoverDescriptorsFor c:CBCharacteristic,error:Error?){for d in c.descriptors ?? []{stamp("DESC \(c.uuid.uuidString) -> \(d.uuid.uuidString)");p.readValue(for:d)}}
 func peripheral(_ p:CBPeripheral,didUpdateValueFor d:CBDescriptor,error:Error?){stamp("DESC_VALUE \(d.uuid.uuidString)=\(String(describing:d.value))")}
 func readAgain(){guard let p=target else{status="먼저 진단 연결을 켜세요";return};for c in chars where c.properties.contains(.read){p.readValue(for:c)};stamp("MANUAL READ")}
}
extension Data{var hex:String{map{String(format:"%02X",$0)}.joined()}}
