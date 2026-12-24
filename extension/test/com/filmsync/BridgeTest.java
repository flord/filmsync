package com.filmsync;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.Socket;
import java.util.Map;

/** Runs without Bitwig: JSON round trip, and the server's connect, echo and reconnect. */
public class BridgeTest {
  public static void main(String[] args) throws Exception {
    String odd = "a \"b\" \\ é \n/Users/x/My Film.mov";
    Map<String, Object> m = Json.parse(Json.write("s", odd, "n", 1.25, "t", 123456789012345L, "b", true, "z", null));
    check(odd.equals(m.get("s")) && Double.valueOf(1.25).equals(m.get("n"))
        && Boolean.TRUE.equals(m.get("b")) && m.get("z") == null, "json round trip");
    check(Json.parse("{ }").isEmpty(), "empty object");
    for (String bad : new String[] {"", "{", "{\"a\"}", "{\"a\":1", "{\"a\":\"\\u12", "[1]", "{\"a\":x}"}) {
      try { Json.parse(bad); check(false, "accepted " + bad); }
      catch (IllegalArgumentException expected) { }
    }
    BridgeServer s = new BridgeServer(47899, c -> c.send("hi"), (c, l) -> c.send("echo " + l), x -> {});
    s.start();
    Thread.sleep(200);
    for (int i = 0; i < 3; i++) {
      try (Socket k = new Socket("127.0.0.1", 47899)) {
        BufferedReader in = new BufferedReader(new InputStreamReader(k.getInputStream(), "UTF-8"));
        check("hi".equals(in.readLine()), "greeting");
        k.getOutputStream().write("{\"x\":1}\n".getBytes());
        check("echo {\"x\":1}".equals(in.readLine()), "echo");
        s.broadcast("all");
        check("all".equals(in.readLine()), "broadcast");
      }
    }
    s.close();
    System.out.println("BridgeTest OK");
  }

  private static void check(boolean ok, String what) {
    if (!ok) throw new AssertionError(what);
  }
}
