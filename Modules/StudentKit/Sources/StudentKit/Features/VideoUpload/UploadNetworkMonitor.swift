import Foundation
import Network

final class UploadNetworkMonitor: UploadNetworkMonitoring, @unchecked Sendable {
  let updates: AsyncStream<Bool>

  // NWPathMonitor delivers callbacks serially on its configured queue.
  private var lastAvailable: Bool?
  private var lastInterfaces: [NWInterface.InterfaceType] = []
  private let monitor: NWPathMonitor
  private let continuation: AsyncStream<Bool>.Continuation

  init() {
    monitor = NWPathMonitor()
    let stream = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
    updates = stream.stream
    continuation = stream.continuation
    monitor.pathUpdateHandler = { [weak self] path in
      self?.publish(path)
    }
    monitor.start(queue: DispatchQueue(label: "com.meetpr.video-upload-network"))
  }

  private func publish(_ path: NWPath) {
    let available = path.status == .satisfied
    let types: [NWInterface.InterfaceType] = [.wifi, .cellular, .wiredEthernet, .loopback, .other]
    let interfaces = types.filter { path.usesInterfaceType($0) }
    guard available != lastAvailable || interfaces != lastInterfaces else { return }
    lastAvailable = available
    lastInterfaces = interfaces
    continuation.yield(available)
  }

  deinit {
    monitor.cancel()
    continuation.finish()
  }
}

protocol UploadNetworkMonitoring: Sendable {
  var updates: AsyncStream<Bool> { get }
}
