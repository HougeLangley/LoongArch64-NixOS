# 音频：PipeWire（Wayland 桌面标准），同时提供 ALSA / PulseAudio 兼容接口
{
  ...
}:

{
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = false;
    pulse.enable = true;
    wireplumber.enable = true;
    # jack：不再全局开（已弃用，会污染 LD_LIBRARY_PATH）；需要 JACK 的应用用 pipewire.jack 的 pw-jack 包装
  };
}
