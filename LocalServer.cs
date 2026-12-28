using System.Diagnostics;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Runtime.InteropServices;

static class LocalServer
{
    public static HttpClient Create(Process server, int port)
    {
        var endpoint = new IPEndPoint(IPAddress.Loopback, port);
        return new HttpClient(new SocketsHttpHandler
        {
            UseProxy = false,
            AllowAutoRedirect = false,
            UseCookies = false,
            ConnectCallback = async (_, cancellation) =>
            {
                var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
                try
                {
                    await socket.ConnectAsync(endpoint, cancellation);
                    // Verify the accepted connection before HTTP can send any headers.
                    int source = ((IPEndPoint)socket.LocalEndPoint!).Port;
                    if (!OwnedBy(port, source, server.Id) || server.HasExited)
                        throw new IOException("Unexpected local server");
                    return new NetworkStream(socket, ownsSocket: true);
                }
                catch
                {
                    socket.Dispose();
                    throw;
                }
            }
        }) { Timeout = TimeSpan.FromSeconds(4), MaxResponseContentBufferSize = 8 * 1024 * 1024 };
    }

    [DllImport("iphlpapi.dll")]
    static extern uint GetExtendedTcpTable([Out] byte[]? table, ref int size, bool sort,
        int family, int tableClass, int reserved);

    static bool OwnedBy(int port, int source, int pid)
    {
        const int IPv4 = 2, OwnerPidConnections = 4;
        int size = 0;
        if (GetExtendedTcpTable(null, ref size, false, IPv4, OwnerPidConnections, 0) != 122) return false;
        byte[] table = new byte[size];
        if (GetExtendedTcpTable(table, ref size, false, IPv4, OwnerPidConnections, 0) != 0) return false;
        // MIB_TCPROW_OWNER_PID has six DWORD fields. Both ports are in network byte order.
        const int Established = 5, Loopback = 0x0100007f;
        var data = MemoryMarshal.Cast<byte, int>(table);
        for (int i = 0; i < data[0]; i++)
        {
            var row = data.Slice(1 + i * 6, 6);
            if (row[0] == Established && row[1] == Loopback && row[3] == Loopback &&
                (ushort)row[2] == (ushort)IPAddress.HostToNetworkOrder((short)port) &&
                (ushort)row[4] == (ushort)IPAddress.HostToNetworkOrder((short)source))
                return row[5] == pid;
        }
        return false;
    }
}
