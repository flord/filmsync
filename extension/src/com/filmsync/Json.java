package com.filmsync;

import java.util.LinkedHashMap;
import java.util.Map;

/** Flat JSON objects only: string, number, boolean and null values. That is all the protocol uses. */
final class Json {
  private Json() {}

  static String write(Object... keyValues) {
    StringBuilder b = new StringBuilder("{");
    for (int i = 0; i < keyValues.length; i += 2) {
      if (i > 0) b.append(',');
      quote(b, (String) keyValues[i]);
      b.append(':');
      Object v = keyValues[i + 1];
      if (v == null) b.append("null");
      else if (v instanceof Double d && (d.isNaN() || d.isInfinite())) b.append("null");
      else if (v instanceof Number || v instanceof Boolean) b.append(v);
      else quote(b, v.toString());
    }
    return b.append('}').toString();
  }

  private static void quote(StringBuilder b, String s) {
    b.append('"');
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c == '"' || c == '\\') b.append('\\').append(c);
      else if (c < 0x20) b.append(String.format("\\u%04x", (int) c));
      else b.append(c);
    }
    b.append('"');
  }

  /** Throws IllegalArgumentException on anything that is not a flat JSON object. */
  static Map<String, Object> parse(String s) {
    return new Parser(s).object();
  }

  private static final class Parser {
    private final String s;
    private int i;

    Parser(String s) { this.s = s; }

    Map<String, Object> object() {
      Map<String, Object> out = new LinkedHashMap<>();
      expect('{');
      if (peek() == '}') { i++; return out; }
      while (true) {
        String key = string();
        expect(':');
        out.put(key, value());
        char c = next();
        if (c == '}') return out;
        if (c != ',') throw bad();
      }
    }

    private Object value() {
      char c = peek();
      if (c == '"') return string();
      int start = i;
      while (i < s.length() && ",} \t".indexOf(s.charAt(i)) < 0) i++;
      String token = s.substring(start, i);
      switch (token) {
        case "true": return Boolean.TRUE;
        case "false": return Boolean.FALSE;
        case "null": return null;
        default: return Double.valueOf(token);
      }
    }

    private String string() {
      expect('"');
      StringBuilder b = new StringBuilder();
      while (true) {
        if (i >= s.length()) throw bad();
        char c = s.charAt(i++);
        if (c == '"') return b.toString();
        if (c != '\\') { b.append(c); continue; }
        if (i >= s.length()) throw bad();
        char e = s.charAt(i++);
        switch (e) {
          case 'n': b.append('\n'); break;
          case 't': b.append('\t'); break;
          case 'r': b.append('\r'); break;
          case 'b': b.append('\b'); break;
          case 'f': b.append('\f'); break;
          case 'u':
            if (i + 4 > s.length()) throw bad();
            b.append((char) Integer.parseInt(s.substring(i, i + 4), 16));
            i += 4;
            break;
          default: b.append(e);
        }
      }
    }

    private char peek() {
      while (i < s.length() && Character.isWhitespace(s.charAt(i))) i++;
      if (i >= s.length()) throw bad();
      return s.charAt(i);
    }

    private char next() { char c = peek(); i++; return c; }

    private void expect(char c) { if (next() != c) throw bad(); }

    private IllegalArgumentException bad() {
      return new IllegalArgumentException("bad JSON at " + i);
    }
  }
}
