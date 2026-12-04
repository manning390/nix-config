{
  flake.aspects.jira = {
    nixos = {config, ...}: let
      user = config.local.identity.username;
    in {
      sops.templates."jiratui" = {
        owner = user;
        group = "users";
        mode = "0600";
        path = "/home/${user}/.config/jiratui/config.yaml";
        content =
          /*
          yaml
          */
          ''
            jira_api_username: "${config.sops.placeholder.workemail}"
            jira_api_token: "${config.sops.placeholder."jira/pat"}"
            jira_api_base_url: "${config.sops.placeholder."jira/url"}"
            jira_api_version: 2
            cloud: false
            # Jira Server/Data Center personal access tokens use Bearer auth.
            use_bearer_authentication: true

            theme: "nord"
            pre_defined_jql_expressions:
              me:
                label: "Assigned to me"
                expression: "assignee = currentUser() ORDER BY updated DESC"
          '';
      };
    };

    homeManager = {pkgs, ...}: {
      home.packages = [
        (pkgs.jiratui.overrideAttrs (old: {
          postPatch =
            (old.postPatch or "")
            + ''
              # Keep Alt+arrows, with plain bracket keys for terminal-friendly paging.
              substituteInPlace src/jiratui/actions/constants.py \
                --replace-fail "'keys': ['alt+left']," "'keys': ['left_square_bracket', 'alt+left']," \
                --replace-fail "'keys': ['alt+right']," "'keys': ['right_square_bracket', 'alt+right'],"
            '';
        }))
      ];
      home.shellAliases.jira = "jiratui ui";
    };
  };
}
