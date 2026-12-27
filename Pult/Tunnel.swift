import Citadel
import Foundation
import NIOCore
import NIOPosix
import NIOSSH

/// Порт компьютера на самом телефоне: http://localhost:ПОРТ внутри приложения. Слушает только 127.0.0.1.
final class Tunnel {
    let localPort: Int
    private let server: Channel

    private init(server: Channel) {
        self.server = server
        localPort = server.localAddress?.port ?? 0
    }

    static func open(to port: Int, via client: SSHClient) async throws -> Tunnel {
        let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.autoRead, value: false) // читаем, когда готова вторая сторона
            .childChannelInitializer { local in
                Task {
                    do {
                        let target = SSHChannelType.DirectTCPIP(
                            targetHost: "localhost", targetPort: port,
                            originatorAddress: try SocketAddress(ipAddress: "127.0.0.1", port: 0))
                        let remote = try await client.createDirectTCPIPChannel(using: target) {
                            $0.pipeline.addHandler(Glue(local))
                        }
                        try await local.pipeline.addHandler(Glue(remote)).get()
                        try await local.setOption(ChannelOptions.autoRead, value: true).get()
                    } catch { local.close(promise: nil) }
                }
                return local.eventLoop.makeSucceededVoidFuture()
            }
        // тот же номер порта, чтобы работали ссылки сайта на самого себя; если занят, любой свободный
        if let same = try? await bootstrap.bind(host: "127.0.0.1", port: port).get() { return Tunnel(server: same) }
        return Tunnel(server: try await bootstrap.bind(host: "127.0.0.1", port: 0).get())
    }

    func close() { server.close(promise: nil) }

    private final class Glue: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        private let other: Channel
        init(_ other: Channel) { self.other = other }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            other.writeAndFlush(unwrapInboundIn(data), promise: nil)
        }
        func channelInactive(context: ChannelHandlerContext) {
            other.close(promise: nil)
            context.fireChannelInactive()
        }
        /// Сервер договорил: SSH сообщает об этом событием, а не закрытием канала.
        func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
            if case ChannelEvent.inputClosed = event { other.close(promise: nil) }
            context.fireUserInboundEventTriggered(event)
        }
        func errorCaught(context: ChannelHandlerContext, error: Error) { context.close(promise: nil) }
    }
}
