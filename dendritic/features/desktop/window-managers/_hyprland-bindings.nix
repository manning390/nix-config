{lib}: rec {
  # Home Manager renders _args as hl.bind(key, handler, options).
  # Descriptions also feed the generated keybinding reference.
  bind = key: description: action: options: {
    _args = [
      key
      (lib.generators.mkLuaInline action)
      ({inherit description;} // options)
    ];
  };
  exec = key: description: command: options:
    bind key description "hl.dsp.exec_cmd(${lib.generators.toLua {} command})" options;
  global = key: description: shortcut:
    bind key description "hl.dsp.global(${lib.generators.toLua {} shortcut})" {};
}
