// Hookshot transformation for the circus generic webhook (payload: circus
// crates/notification/src/channel/delivery.rs). Paste into the webhook's
// uk.half-shot.matrix-hookshot.generic.hook state event as transformationFunction.
const quiet = ["success", "pending", "skipped"];
if (quiet.includes(data.build_status)) {
  result = { version: "v2", empty: true };
} else {
  const commit = String(data.commit_hash || "").slice(0, 8);
  const icon = data.build_status === "failure" ? "❌" : "⚠️";
  const project = data.project_url
    ? `[${data.project_name}](${data.project_url.replace(/\.git$/, "")})`
    : data.project_name;
  const commitLink = data.project_url
    ? `[${commit}](${data.project_url.replace(/\.git$/, "")}/commit/${data.commit_hash})`
    : commit;
  result = {
    version: "v2",
    plain: `${icon} circus ${data.build_status}: ${project} ${data.build_job} at ${commitLink} (build ${data.build_id})`,
  };
}
