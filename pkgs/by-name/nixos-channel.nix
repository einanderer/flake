{
  writeShellApplication,
  writeText,
  curl,
  jq,
  coreutils,
  util-linux,
  ...
}:
let
  # Input: the Prometheus query result. Output: one waybar JSON object, or nothing when the channel data is missing.
  status = writeText "nixos-channel.jq" ''
    def age: if . >= 86400 then "\(. / 86400 | floor)d" else "\(. / 3600 | floor)h" end;
    def metric($name): first(.data.result[] | select(.metric.__name__ == $name));

    metric("channel_revision").metric as $head
    | (metric("channel_update_time").value[1] | tonumber) as $updated
    | ([metric("hydra_job_failed").value[1]] == ["1"]) as $failing
    | ([$updated - $modified, 0] | max) as $behind
    | (
        if $head.revision == $rev then { class: "ok", text: "✓" }
        elif $behind > 7 * 86400 then { class: "stale", text: "↑ \($behind | age)" }
        else { class: "behind", text: "↑ \($behind | age)" }
        end
      ) as $state
    | {
        text: ($state.text + if $failing then " !" else "" end),
        class: $state.class,
        tooltip: (
          [
            "\($channel) (\($head.status))",
            "system: \($rev[:12]) from \($modified | strftime("%Y-%m-%d"))",
            "channel: \($head.revision[:12]), updated \(now - $updated | age) ago"
          ]
          + if $failing then [ "Hydra job is failing, the channel is not advancing" ] else [ ] end
          | join("\n")
          | @html
        )
      }
  '';
in
writeShellApplication {
  name = "nixos-channel";
  runtimeInputs = [
    curl
    jq
    coreutils
    util-linux
  ];
  text = ''
    if [ $# -ne 3 ]; then
      echo "usage: nixos-channel CHANNEL NIXPKGS_REV NIXPKGS_LAST_MODIFIED" >&2
      exit 2
    fi
    channel=$1 rev=$2 modified=$3

    poll() {
      curl -fs --max-time 15 -G https://prometheus.nixos.org/api/v1/query \
        --data-urlencode "query={__name__=~\"channel_revision|channel_update_time|hydra_job_failed\",channel=\"$channel\"}" \
        | jq -ce --arg channel "$channel" --arg rev "$rev" --argjson modified "$modified" -f ${status}
    }

    # waybar reads one status per line for as long as this runs
    while :; do
      if poll; then
        delay=1800
      else
        jq -cn --arg channel "$channel" \
          '{ text: "?", class: "offline", tooltip: "\($channel): no channel data, retrying every minute" }'
        delay=60
      fi
      # waybar signals only this shell when it is killed itself: pdeathsig ends the sleep with it
      setpriv --pdeathsig TERM sleep "$delay"
    done
  '';
}
