import 'package:grpc/grpc.dart' as grpc;

grpc.ClientChannel createGrpcChannel(int port) => grpc.ClientChannel(
      '127.0.0.1',
      port: port,
      options: const grpc.ChannelOptions(
        credentials: grpc.ChannelCredentials.insecure(),
        keepAlive: grpc.ClientKeepAliveOptions(),
        idleTimeout: Duration(seconds: 50),
        connectionTimeout: Duration(seconds: 50),
        connectTimeout: Duration(seconds: 50),
      ),
    );

grpc.CallOptions createGrpcCallOptions(String authToken) => grpc.CallOptions(
      metadata: <String, String>{'authorization': 'Bearer $authToken'},
    );
