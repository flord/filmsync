package com.filmsync;

import com.bitwig.extension.api.PlatformType;
import com.bitwig.extension.controller.AutoDetectionMidiPortNamesList;
import com.bitwig.extension.controller.ControllerExtension;
import com.bitwig.extension.controller.ControllerExtensionDefinition;
import com.bitwig.extension.controller.api.ControllerHost;
import java.util.UUID;

public class FilmSyncExtensionDefinition extends ControllerExtensionDefinition {
  static final String VERSION = "0.2";
  private static final UUID ID = UUID.fromString("7a0a0b7e-52c5-4a3e-9d0f-3f1f5f0c6b21");

  @Override public String getName() { return "FilmSync"; }
  @Override public String getAuthor() { return "FilmSync"; }
  @Override public String getVersion() { return VERSION; }
  @Override public UUID getId() { return ID; }
  @Override public String getHardwareVendor() { return "FilmSync"; }
  @Override public String getHardwareModel() { return "FilmSync"; }
  @Override public int getRequiredAPIVersion() { return 18; }
  @Override public int getNumMidiInPorts() { return 0; }
  @Override public int getNumMidiOutPorts() { return 0; }

  @Override
  public void listAutoDetectionMidiPortNames(
      AutoDetectionMidiPortNamesList list, PlatformType platformType) {}

  @Override
  public ControllerExtension createInstance(ControllerHost host) {
    return new FilmSyncExtension(this, host);
  }
}
