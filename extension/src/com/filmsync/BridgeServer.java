package com.filmsync;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.BiConsumer;
import java.util.function.Consumer;

/** Newline-delimited JSON over loopback TCP. Never blocks the caller of {@link #broadcast}. */
final class BridgeServer {
  private static final int QUEUE_SIZE = 512;

  private final int port;
  private final BiConsumer<Client, String> onLine;
  private final Consumer<Client> onConnect;
  private final Consumer<String> log;
  private final List<Client> clients = new CopyOnWriteArrayList<>();
  private volatile ServerSocket server;
  private volatile boolean closed;

  BridgeServer(int port, Consumer<Client> onConnect, BiConsumer<Client, String> onLine,
      Consumer<String> log) {
    this.port = port;
    this.onConnect = onConnect;
    this.onLine = onLine;
    this.log = log;
  }

  void start() {
    daemon("filmsync-accept", this::acceptLoop);
  }

  void broadcast(String line) {
    for (Client c : clients) c.send(line);
  }

  void close() {
    closed = true;
    closeQuietly(server);
    for (Client c : clients) c.close();
  }

  private void acceptLoop() {
    boolean reported = false;
    while (!closed) {
      try (ServerSocket s = new ServerSocket()) {
        s.setReuseAddress(true);
        s.bind(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), port));
        server = s;
        reported = false;
        log.accept("FilmSync listening on 127.0.0.1:" + port);
        while (!closed) new Client(s.accept()).start();
      } catch (IOException e) {
        if (closed) return;
        // A just-reloaded extension can briefly hold the port, so keep trying.
        if (!reported) log.accept("FilmSync cannot listen on port " + port + ": " + e.getMessage());
        reported = true;
        try { Thread.sleep(500); } catch (InterruptedException ie) { return; }
      }
    }
  }

  private static void daemon(String name, Runnable r) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    t.start();
  }

  private static void closeQuietly(AutoCloseable c) {
    if (c == null) return;
    try { c.close(); } catch (Exception ignored) { /* already gone */ }
  }

  final class Client {
    private final Socket socket;
    private final BlockingQueue<String> queue = new ArrayBlockingQueue<>(QUEUE_SIZE);

    Client(Socket socket) { this.socket = socket; }

    void start() throws IOException {
      socket.setTcpNoDelay(true);
      clients.add(this);
      daemon("filmsync-write", this::writeLoop);
      daemon("filmsync-read", this::readLoop);
      onConnect.accept(this);
    }

    void send(String line) {
      // A client that stops reading is dropped rather than allowed to stall Bitwig.
      if (!queue.offer(line)) close();
    }

    void close() {
      clients.remove(this);
      closeQuietly(socket);
      queue.clear();
      queue.offer("");
    }

    private void writeLoop() {
      try {
        OutputStream out = socket.getOutputStream();
        while (!socket.isClosed()) {
          String line = queue.take();
          if (line.isEmpty()) continue;
          out.write((line + "\n").getBytes(StandardCharsets.UTF_8));
          out.flush();
        }
      } catch (IOException | InterruptedException e) {
        close();
      }
    }

    private void readLoop() {
      try (BufferedReader in = new BufferedReader(
          new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8))) {
        String line;
        while ((line = in.readLine()) != null) {
          if (!line.isBlank()) onLine.accept(this, line);
        }
      } catch (IOException ignored) {
        // Disconnected.
      } finally {
        close();
      }
    }
  }
}
