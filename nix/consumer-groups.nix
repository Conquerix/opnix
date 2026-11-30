{
  cfg,
  declarativeConfig,
  lib,
  opnix,
  opnixGroup,
  pkgs,
  utils,
}: let
  integration = cfg.systemdIntegration;
  unit = consumer: "opnix-${consumer}";
  consumerOf = output: let
    services =
      if builtins.isList output.services
      then output.services
      else builtins.attrNames output.services;
    consumer = builtins.head services;
  in
    if builtins.length services == 1 && builtins.match "[A-Za-z0-9_-]+" consumer != null && !lib.hasPrefix "opnix-" consumer
    then consumer
    else throw "OpNix: '${output.name}' must declare exactly one service (without .service) with groupByConsumer enabled";
  secrets = builtins.groupBy consumerOf declarativeConfig.secrets;
  templates = builtins.groupBy consumerOf declarativeConfig.templates;
  consumers = lib.unique (builtins.attrNames secrets ++ builtins.attrNames templates);
  provision = consumer: let
    name = unit consumer;
    hashFile = "${integration.changeDetection.hashFile}.${consumer}";
    configFile = pkgs.writeText "${name}.json" (builtins.toJSON (declarativeConfig
      // {
        secrets = secrets.${consumer} or [];
        templates = templates.${consumer} or [];
        systemdIntegration =
          integration
          // {
            changeDetection = integration.changeDetection // {inherit hashFile;};
          };
      }));
    fetch = utils.escapeSystemdExecArgs [
      (lib.getExe' opnix "opnix")
      "secret"
      "-token-file"
      cfg.tokenFile
      "-config"
      configFile
      "-output"
      cfg.outputDir
    ];
    network = ["network-online.target" "nss-lookup.target"];
  in {
    ${name} = {
      description = "Provision ${consumer} secrets with OpNix";
      after = network;
      wants = network;
      unitConfig.RequiresMountsFor = [cfg.outputDir (builtins.dirOf hashFile) (builtins.dirOf cfg.tokenFile)];
      path = [pkgs.systemd];
      reloadIfChanged = true;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
        TimeoutStartSec = "3min";
        ExecStart = fetch;
        ExecReload = fetch;
      };
    };
    ${consumer} = rec {
      after = ["${name}.service"];
      wants = after;
    };
  };
in {
  assertions = [
    {
      assertion = integration.enable && integration.changeDetection.enable;
      message = "OpNix: groupByConsumer requires systemd integration and change detection";
    }
    {
      assertion = cfg.configFiles == [] && integration.services == [] && !integration.polling.enable;
      message = "OpNix: groupByConsumer does not support configFiles, global systemd services, or polling";
    }
  ];
  systemd.tmpfiles.settings.opnix = {
    ${cfg.outputDir}.d = {mode = "0711";};
    ${cfg.tokenFile}.z = {
      mode = "0640";
      user = "root";
      group = opnixGroup;
    };
  };
  systemd.services = lib.mkMerge (map provision consumers);
}
