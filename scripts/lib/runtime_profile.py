#!/usr/bin/env python3
# Copyright openbkn.ai
#
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

"""Declarative runtime delivery profiles; no product-specific tools or policies."""
import argparse
import base64
import copy
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys

STATE_NAME = "openbkn-runtime-profile"
API = "deploy.openbkn.ai/runtime-profile/v1"
NAME = re.compile(r"[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\Z")
MISSING = object()
EDITIONS = ("community", "professional", "enterprise", "industry")
IMAGE_COORDINATE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/@+-]*")
BUILD_TAG = re.compile(r"(?P<version>\d+\.\d+\.\d+)-(?P<branch>[a-z0-9.-]+)\.(?P<stamp>\d{14})\.sha[0-9a-f]+\Z")


def run(args, payload=None, timeout=180):
    result = subprocess.run(args, input=payload, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        # Helm/Kubernetes diagnostics can include rendered credentials.
        raise ValueError(f"{args[0]} {args[1]} failed; inspect the resource without logging credentials")
    return result.stdout


def read(path):
    text = Path(path).read_text(encoding="utf-8")
    if len(text) > 384 * 1024:
        raise ValueError("Runtime profile exceeds the size limit")
    return json.loads(text)


def write(path, value):
    path = Path(path)
    path.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
    path.chmod(0o600)


def get(kind, name, namespace):
    raw = run(["kubectl", "get", kind, name, "-n", namespace, "--ignore-not-found", "-o", "json"])
    return json.loads(raw) if raw.strip() else None


def value_at(values, path, default=MISSING):
    for part in path.split("."):
        if not isinstance(values, dict) or part not in values:
            return default
        values = values[part]
    return values


def set_value(values, path, value):
    parts = path.split(".")
    for part in parts[:-1]:
        values = values.setdefault(part, {})
        if not isinstance(values, dict):
            raise ValueError("Runtime value path conflicts with an existing non-object field")
    values[parts[-1]] = copy.deepcopy(value)


def validate(profile, version, releases, chart_versions=None):
    if not isinstance(profile, dict) or profile.get("apiVersion") != API:
        raise ValueError("Unsupported runtime profile")
    entries = profile.get("releases")
    addons = profile.get("addons", {})
    if not isinstance(entries, dict) or set(entries) - set(releases):
        raise ValueError("Runtime profile requires releases absent from the platform manifest")
    if not isinstance(addons, dict) or (not entries and not addons) or set(addons) & set(releases):
        raise ValueError("Runtime add-ons must be distinct from platform releases")
    for name, addon in addons.items():
        if (not NAME.fullmatch(name) or not isinstance(addon, dict)
                or not re.fullmatch(r"oci://[A-Za-z0-9][A-Za-z0-9./:_-]*", addon.get("chart", ""))
                or addon["chart"].rsplit("/", 1)[-1] != name
                or not re.fullmatch(r"[0-9]+[.][0-9]+[.][0-9]+(?:-[A-Za-z0-9.-]+)?", addon.get("chartVersion", ""))
                or addon.get("minEdition") not in EDITIONS
                or not isinstance(addon.get("values"), dict)):
            raise ValueError("Invalid runtime add-on declaration")
        image = addon["values"].get("image")
        if not isinstance(image, dict) or set(image) != {"registry", "repository"} or any(
            not isinstance(value, str) or not IMAGE_COORDINATE.fullmatch(value)
            for value in image.values()
        ):
            raise ValueError("Runtime add-ons require unpinned image registry and repository")
        pull_secrets = addon["values"].get("imagePullSecrets", [])
        if not isinstance(pull_secrets, list) or any(
            not isinstance(item, dict) or set(item) != {"name"}
            or not isinstance(item["name"], str) or not NAME.fullmatch(item["name"])
            for item in pull_secrets
        ):
            raise ValueError("Invalid runtime add-on pull Secret references")
    actual = profile.get("platformVersion")
    if version == "main" and chart_versions and entries:
        image_releases = {name for name, entry in entries.items()
                          if isinstance(entry, dict) and isinstance(entry.get("values"), dict)
                          and entry["values"].get("image")}
        targets = {name: chart_versions.get(name, "") for name in (image_releases or entries)}
        mismatched = {name: target for name, target in targets.items()
                      if target.split("-", 1)[0] != actual}
        if mismatched:
            detail = ", ".join(f"{name}={target or 'missing'}" for name, target in mismatched.items())
            raise ValueError(f"Runtime profile platform version {actual} does not match target Chart versions ({detail}); provide the matching delivery profile")
    elif (version != "main" or entries) and actual != version:
        raise ValueError(f"Runtime profile platform version {actual} does not match target version {version}; provide the matching delivery profile")
    if not NAME.fullmatch(profile.get("name", "")):
        raise ValueError("Invalid runtime profile name")
    for name, entry in entries.items():
        if not NAME.fullmatch(name) or not isinstance(entry, dict) or not isinstance(entry.get("values"), dict):
            raise ValueError("Invalid runtime release values")
        if "workload" in entry:
            workload = entry["workload"]
            if not isinstance(workload, dict) or not all(NAME.fullmatch(workload.get(k, "")) for k in ("name", "container")):
                raise ValueError("Invalid runtime workload identity")
        for field in ("removeEnv", "requiredManifestStrings", "exclusiveValues"):
            if not isinstance(entry.get(field, []), list) or any(not isinstance(x, str) or not x for x in entry.get(field, [])):
                raise ValueError("Invalid runtime release requirements")
        envs(entry["values"].get("extraEnv", []))
        image = entry["values"].get("image", {})
        if not isinstance(image, dict):
            raise ValueError("Invalid runtime image values")
        for field in ("registry", "repository", "tag"):
            if field in image and (not isinstance(image[field], str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:/@+-]*", image[field])):
                raise ValueError("Invalid runtime image coordinate")
        mapping = entry.get("valueEnv", {})
        if not isinstance(mapping, dict) or any(not isinstance(k, str) or not all(k.split(".")) or not isinstance(v, str) or not v for k, v in mapping.items()):
            raise ValueError("Invalid runtime environment mapping")
    declared = profile.get("secrets", [])
    if not isinstance(declared, list) or len(declared) > 16:
        raise ValueError("Invalid runtime Secret declarations")
    names = set()
    for secret in declared:
        name = secret.get("name", "")
        if not NAME.fullmatch(name) or name in names or not isinstance(secret.get("keys"), dict) or not secret["keys"]:
            raise ValueError("Invalid or duplicate runtime Secret declaration")
        names.add(name)
        for key, spec in secret["keys"].items():
            if not NAME.fullmatch(key) or spec != {"bytes": 32, "encoding": "base64"}:
                raise ValueError("Unsupported runtime key contract")


def envs(values):
    if not isinstance(values, list):
        raise ValueError("Runtime extraEnv must be an array")
    result = {}
    for item in values:
        if not isinstance(item, dict) or not isinstance(item.get("name"), str) or item["name"] in result:
            raise ValueError("Invalid or duplicate runtime environment entry")
        result[item["name"]] = item
    return result


def equivalent(a, b):
    if isinstance(a, str) and isinstance(b, str):
        try:
            return json.loads(a) == json.loads(b)
        except ValueError:
            pass
    return a == b


def decode_key(encoded):
    try:
        value = base64.b64decode(encoded, validate=True)
        raw = base64.b64decode(value, validate=True)
        if len(raw) != 32 or base64.b64encode(raw) != value:
            raise ValueError()
        return raw
    except (ValueError, TypeError):
        raise ValueError("Runtime keys must be valid Base64-encoded 32-byte keys; restore the existing Secret") from None


def validate_secret(resource, spec):
    data = resource.get("data", {})
    if any(key not in data for key in spec["keys"]):
        raise ValueError(f"Existing Secret {spec['name']} is incomplete; restore it instead of rotating keys")
    decoded = [decode_key(data[key]) for key in spec["keys"]]
    if len(set(decoded)) != len(decoded):
        raise ValueError(f"Secret {spec['name']} keys must differ; restore the existing Secret")


def newest_image_tag(image, branch, auth_file=None):
    registry = image.get("registry", "")
    repository = image.get("repository", "")
    if not registry or not repository:
        raise ValueError("Runtime image registry and repository are required for --latest")
    reference = f"{registry}/{repository}"
    try:
        auth_args = ["--authfile", str(auth_file)] if auth_file else []
        tags = json.loads(run(["skopeo", "list-tags", *auth_args, f"docker://{reference}"]))["Tags"]
    except FileNotFoundError:
        raise ValueError("--latest for runtime images requires skopeo; install it or use --image-tag") from None
    except (KeyError, TypeError, json.JSONDecodeError):
        raise ValueError(f"Cannot list runtime image tags for {reference}") from None
    if not isinstance(tags, list):
        raise ValueError(f"Cannot list runtime image tags for {reference}")
    channel = branch.replace("/", "-")
    candidates = [(match.group("stamp"), tag) for tag in tags
                  if isinstance(tag, str) and (match := BUILD_TAG.fullmatch(tag)) and match.group("branch") == channel]
    if not candidates:
        raise ValueError(f"No timestamped {branch} runtime image in {reference}; use --image-tag")
    return max(candidates)[1]


def commercial_values(current, desired, previous):
    """Keep user overrides while updating defaults previously owned by this delivery."""
    result = copy.deepcopy(current)
    for key, value in desired.items():
        old = previous.get(key, MISSING)
        existing = current.get(key, MISSING)
        if isinstance(value, dict) and isinstance(existing, dict):
            result[key] = commercial_values(existing, value, old if isinstance(old, dict) else {})
        elif existing is MISSING or existing == old:
            result[key] = copy.deepcopy(value)
    # Image selection is always owned by the locked delivery, never stale Helm values.
    if 'image' in desired:
        result['image'] = {**copy.deepcopy(current.get('image', {})), **copy.deepcopy(desired['image'])}
    return result


def commercial_overrides(values, overrides):
    result = copy.deepcopy(values)
    for key, value in overrides.items():
        if key == 'extraEnv':
            entries = envs(result.get(key, []))
            entries.update(envs(value))
            result[key] = list(entries.values())
        elif isinstance(value, dict) and isinstance(result.get(key), dict):
            result[key] = commercial_overrides(result[key], value)
        else:
            result[key] = copy.deepcopy(value)
    return result


def prepare(args):
    directory = Path(args.state)
    saved = get("secret", STATE_NAME, args.namespace)
    old = json.loads(base64.b64decode(saved["data"]["profile.json"], validate=True)) if saved else None
    profile = read(args.profile) if args.profile else old
    if profile is None:
        if getattr(args, "image_tag", ""):
            raise ValueError("--image-tag requires an enterprise runtime profile")
        return
    commercial = getattr(args, 'commercial', False)
    if profile.get('commercialDelivery') and not commercial:
        raise ValueError('This installation requires --offline and the matching --commercial-manifest')
    if commercial and not profile.get('commercialDelivery'):
        raise ValueError('Commercial installation requires a compiled commercial delivery')
    chart_versions = dict(item.split("=", 1) for item in getattr(args, "chart_versions", []))
    validate(profile, args.version, args.releases, chart_versions)
    if old:
        suspended = set(profile.get('suspendedReleases', [])) if commercial and old.get('commercialDelivery') else set()
        if suspended - {'kb-api'} or suspended & set(profile['releases']):
            raise ValueError('Invalid suspended commercial releases')
        validate(old, old.get("platformVersion"), list(set(args.releases) | suspended))
        if (old["name"] != profile["name"] or set(old["releases"]) - set(profile["releases"]) - suspended
                or set(old.get("addons", {})) - set(profile.get("addons", {}))):
            raise ValueError("Another runtime profile already owns installed releases; refusing to discard its configuration")
        declarations = {item["name"]: item for item in profile.get("secrets", [])}
        if any(declarations.get(item["name"]) != item for item in old.get("secrets", [])):
            raise ValueError("Runtime key ownership changed; retain the existing key contract instead of replacing keys")
    # Old delivery profiles may contain a package-time image tag. It is not a
    # lasting version selection: only this install's flags may override a Chart.
    profile = copy.deepcopy(profile)
    image_tag = getattr(args, "image_tag", "")
    latest_branch = getattr(args, "latest_branch", "")
    selected_tags = {}
    for release, entry in profile["releases"].items():
        image = entry["values"].get("image")
        if image is None:
            continue
        if not commercial:
            image.pop("tag", None)
        if image_tag:
            selected_tags[release] = image_tag
        elif latest_branch:
            selected_tags[release] = newest_image_tag(image, latest_branch)
            if not selected_tags[release].startswith(f"{profile['platformVersion']}-"):
                raise ValueError(f"Runtime image {release} tag {selected_tags[release]} does not match platform version {profile['platformVersion']}")
    if saved:
        write(directory / "previous-state.json", saved)
    write(directory / "profile.json", profile)
    secret_cache = {}

    def lookup(name):
        if name not in secret_cache:
            secret_cache[name] = get("secret", name, args.namespace)
        return secret_cache[name]

    observed = {}
    for release, entry in profile["releases"].items():
        listed = run(["helm", "list", "--all", "-q", "-n", args.namespace, "--filter", "^" + re.escape(release) + "$"])
        current = json.loads(run(["helm", "get", "values", release, "-n", args.namespace, "-o", "json"])) if listed.strip() else {}
        current = current or {}
        active = envs(current.get("extraEnv", []))
        workload = entry.get("workload")
        if workload:
            deployment = get("deployment", workload["name"], args.namespace)
            if deployment:
                containers = deployment["spec"]["template"]["spec"]["containers"]
                selected = [c for c in containers if c["name"] == workload["container"]]
                if len(selected) != 1:
                    raise ValueError("Runtime workload container identity changed")
                live = envs(selected[0].get("env", []))
                # Capture manual runtime patches for managed names only; do not
                # turn every chart-generated environment variable into an override.
                for name in envs(entry["values"].get("extraEnv", [])):
                    if name in live:
                        active[name] = live[name]
                for field, env_name in entry.get("valueEnv", {}).items():
                    if env_name in live:
                        if "value" not in live[env_name]:
                            raise ValueError("Cannot normalize a non-literal runtime environment mapping")
                        value = live[env_name]["value"]
                        if field in entry.get("exclusiveValues", []) or value not in (None, ""):
                            set_value(current, field, value)
                write(directory / f"{release}.deployment.json", deployment)
        previous = (old or {}).get("releases", {}).get(release, {}).get("values", {})
        for field in entry.get("exclusiveValues", []):
            value = current.get(field)
            if value not in (None, "") and not equivalent(value, previous.get(field)) and not equivalent(value, entry["values"].get(field)):
                raise ValueError(f"{release} already has another extension provider; refusing to overwrite {field}")
        observed[release] = copy.deepcopy(active)
        desired = commercial_values(current, entry["values"], previous) if commercial else copy.deepcopy(entry["values"])
        if commercial and 'image' not in entry['values'] and isinstance(desired.get('image'), dict):
            desired['image']['registry'] = profile['offlineRegistry'] + '/openbkn-ai'
        if commercial and 'extraEnv' in entry['values']:
            desired['extraEnv'] = copy.deepcopy(entry['values']['extraEnv'])
        desired["namespace"] = args.namespace
        if release in selected_tags:
            desired["image"]["tag"] = selected_tags[release]
        for field in entry.get("valueEnv", {}):
            if field in entry.get("exclusiveValues", []):
                continue
            existing = value_at(current, field)
            previous_value = value_at(previous, field)
            if existing is not MISSING and existing not in (None, "") and (previous_value is MISSING or not equivalent(existing, previous_value)):
                set_value(desired, field, existing)
        previous_env = envs(previous.get("extraEnv", []))
        for name, default in envs(desired.get("extraEnv", [])).items():
            existing = active.get(name)
            reference = default.get("valueFrom", {}).get("secretKeyRef")
            if reference:
                # The Secret provisioning phase retains any existing key
                # material before normalizing these fields to durable references.
                active[name] = default
            elif existing is None or existing == previous_env.get(name):
                active[name] = default
        for name in entry.get("removeEnv", []):
            active.pop(name, None)
        if "extraEnv" in desired:
            desired["extraEnv"] = list(active.values())
        if commercial:
            desired = commercial_overrides(desired, entry.get('environmentValues', {}))
            pull_secret = profile.get('commercialPullSecret')
            if pull_secret and entry.get('values', {}).get('image', {}).get('registry', '').endswith('/openbkn-ai-ee'):
                existing_secrets = desired.setdefault('imagePullSecrets', [])
                if not isinstance(existing_secrets, list):
                    raise ValueError(f'{release} imagePullSecrets must be a list')
                if not any(isinstance(item, dict) and item.get('name') == pull_secret for item in existing_secrets):
                    existing_secrets.append({'name': pull_secret})
            for field in entry.get('requiredValues', []):
                if value_at(desired, field, None) in (None, ''):
                    raise ValueError(f'Commercial release {release} requires {field}; provide --commercial-values or retain existing Helm configuration')
        write(directory / f"{release}.values.json", desired)

    pending = []
    for spec in profile.get("secrets", []):
        name = spec["name"]
        existing = lookup(name)
        supplied = {}
        expected = bool(old and any(s["name"] == name for s in old.get("secrets", [])))
        for release, entry in profile["releases"].items():
            for env_name, default in envs(entry["values"].get("extraEnv", [])).items():
                target = default.get("valueFrom", {}).get("secretKeyRef", {})
                if target.get("name") != name or target.get("key") not in spec["keys"]:
                    continue
                current = observed[release].get(env_name)
                if not current:
                    continue
                ref = current.get("valueFrom", {}).get("secretKeyRef")
                if ref:
                    expected = expected or ref.get("name") == name
                    source = lookup(ref["name"])
                    if not source or ref["key"] not in source.get("data", {}):
                        raise ValueError("A previously used runtime key is missing; restore its Secret")
                    supplied[target["key"]] = source["data"][ref["key"]]
                elif "value" in current:
                    supplied[target["key"]] = base64.b64encode(current["value"].encode()).decode()
                else:
                    raise ValueError("Cannot recover the existing runtime key source")
        if existing:
            validate_secret(existing, spec)
            if any(existing["data"][key] != value for key, value in supplied.items()):
                raise ValueError("Existing workload keys conflict with the persistent Secret; restore consistent key material")
            continue
        if expected:
            raise ValueError(f"Previously used Secret {name} is missing; restore it instead of generating replacement keys")
        if supplied and set(supplied) != set(spec["keys"]):
            raise ValueError("Existing runtime key material is incomplete; restore all keys")
        data = supplied or {key: base64.b64encode(base64.b64encode(secrets.token_bytes(32))).decode() for key in spec["keys"]}
        resource = {"apiVersion": "v1", "kind": "Secret", "metadata": {"name": name, "namespace": args.namespace, "annotations": {"helm.sh/resource-policy": "keep"}}, "type": "Opaque", "data": data}
        validate_secret(resource, spec)
        pending.append(resource)
    write(directory / "pending-secrets.json", pending)


def apply(args):
    directory = Path(args.state)
    profile = read(directory / "profile.json")
    for resource in read(directory / "pending-secrets.json"):
        name = resource["metadata"]["name"]
        existing = get("secret", name, args.namespace)
        if existing:
            if existing.get("data") != resource["data"]:
                raise ValueError("Runtime Secret was concurrently created; rerun installation to reuse it")
            continue
        run(["kubectl", "create", "-f", "-"], json.dumps(resource))
    previous_path = directory / "previous-state.json"
    current = get("secret", STATE_NAME, args.namespace)
    previous = read(previous_path) if previous_path.exists() else None
    if (current or {}).get("metadata", {}).get("resourceVersion") != (previous or {}).get("metadata", {}).get("resourceVersion"):
        raise ValueError("Runtime delivery profile changed concurrently; rerun installation")
    state = copy.deepcopy(current) if current else {"apiVersion": "v1", "kind": "Secret", "type": "Opaque", "metadata": {"name": STATE_NAME, "namespace": args.namespace}, "data": {}}
    state.setdefault("data", {})["profile.json"] = base64.b64encode(json.dumps(profile, ensure_ascii=False).encode()).decode()
    run(["kubectl", "replace" if current else "create", "-f", "-"], json.dumps(state))


def addon_pull_auth(namespace, image, pull_secrets, directory):
    if not pull_secrets:
        return None
    registry = image["registry"].split("/", 1)[0]
    for item in pull_secrets:
        name = item["name"]
        resource = get("secret", name, namespace)
        if not resource:
            continue
        data = resource.get("data", {})
        if ".dockerconfigjson" in data:
            config = json.loads(base64.b64decode(data[".dockerconfigjson"], validate=True))
            if registry in config.get("auths", {}):
                path = directory / f"{name}.registry.json"
                write(path, {"auths": {registry: config["auths"][registry]}})
                return path
    auth_file = os.environ.get("REGISTRY_AUTH_FILE")
    config = read(auth_file) if auth_file else {}
    credentials = config.get("auths", {}).get(registry)
    name = pull_secrets[0]["name"]
    if not credentials or get("secret", name, namespace):
        raise ValueError(f"Runtime add-on image access requires {name} with credentials for {registry}")
    path = directory / f"{name}.registry.json"
    write(path, {"auths": {registry: credentials}})
    resource = {"apiVersion": "v1", "kind": "Secret",
                "metadata": {"name": name, "namespace": namespace}, "type": "kubernetes.io/dockerconfigjson",
                "data": {".dockerconfigjson": base64.b64encode(path.read_bytes()).decode()}}
    run(["kubectl", "create", "-f", "-"], json.dumps(resource))
    return path


def sandbox_gateway_files(namespace, chart, config, values_file, extra, directory):
    """Values files that carry the Sandbox REST gateway defaults, lowest priority first.

    Sandbox executors reach the platform REST gateway (the OSDK face), and the
    egress rule that allows it needs the ingress controller's selector, or its
    node addresses when it runs on the host network. The complete installer
    discovers both for a Sandbox it installs itself; an Enterprise add-on is
    installed here, so the same discovery runs here. Operator choices already on
    the release win over discovery, as they do for the core releases.
    """
    import sandbox_gateway

    files = []
    preserved = {}
    if run(["helm", "list", "--all", "-q", "-n", namespace, "--filter", "^sandbox$"]).strip():
        preserved = sandbox_gateway.preserve(
            json.loads(run(["helm", "get", "values", "sandbox", "-n", namespace, "-o", "json"])))
    preserved_file = directory / "sandbox.preserved.json"
    write(preserved_file, preserved)
    rendered = run(["helm", "template", "sandbox", *chart, "--namespace", namespace,
                    "-f", config, "-f", str(preserved_file), "-f", str(values_file), *extra])
    if not sandbox_gateway.base_url({"manifest": rendered}):
        def optional(*command):
            try:
                return json.loads(run(list(command)))
            except ValueError:
                return {}

        selector = "app.kubernetes.io/name=ingress-nginx,app.kubernetes.io/component=controller"
        services = json.loads(run(["kubectl", "get", "services", "--all-namespaces", "-l", selector, "-o", "json"]))
        defaults = sandbox_gateway.discover(
            services, optional("kubectl", "get", "nodes", "-o", "json"),
            optional("kubectl", "get", "pods", "--all-namespaces", "-l", selector, "-o", "json"))
        defaults_file = directory / "sandbox.gateway.json"
        write(defaults_file, defaults)
        files.append(defaults_file)
    files.append(preserved_file)
    return files


def install_addons(args):
    directory = Path(args.state)
    if not (directory / "profile.json").is_file():
        return
    profile = read(directory / "profile.json")
    addons = profile.get("addons", {})
    if not addons:
        return
    raw = run(["kubectl", "exec", "-n", args.namespace, "deploy/bkn-safe", "--",
               "curl", "-fsS", "--max-time", "10", "http://127.0.0.1:3000/api/safe/v1/internal/license/status"])
    license_status = json.loads(raw)
    if not isinstance(license_status, dict) or not isinstance(license_status.get("state"), str):
        raise ValueError("Cannot determine the platform license state for runtime add-ons")
    edition = license_status.get("edition")
    valid = license_status["state"] == "valid"
    for name, addon in addons.items():
        if not valid or edition not in EDITIONS or EDITIONS.index(edition) < EDITIONS.index(addon["minEdition"]):
            print(f"Skipping {name}: requires an active {addon['minEdition']} license")
            continue
        values = copy.deepcopy(addon["values"])
        version = addon["chartVersion"]
        image = values["image"]
        auth_file = None
        if not args.offline_registry:
            auth_file = addon_pull_auth(args.namespace, image, values.get("imagePullSecrets", []), directory)
        if args.image_tag:
            image["tag"] = args.image_tag
        elif args.latest_branch:
            tag = newest_image_tag(image, args.latest_branch, auth_file)
            if not tag.startswith(f"{profile['platformVersion']}-"):
                raise ValueError(f"Runtime add-on {name} image tag does not match platform version")
            image["tag"] = tag
            version = tag
        else:
            image["tag"] = version
        if args.offline_registry:
            image["registry"] = f"{args.offline_registry}/{image['registry'].rsplit('/', 1)[-1]}"
            values["imagePullSecrets"] = []
        chart_name = f"{name}-{version}.tgz"
        roots = [Path(args.charts_dir)] if args.charts_dir else []
        if args.profile:
            roots.append(Path(args.profile).resolve().parent / "charts")
        local_chart = next((root / chart_name for root in roots if (root / chart_name).is_file()), None)
        if args.offline_registry and not local_chart:
            raise ValueError(f"Offline runtime add-on requires {chart_name} in the supplied charts directory or delivery bundle")
        chart = [str(local_chart)] if local_chart else [addon["chart"], "--version", version]
        values_file = directory / f"{name}.addon.values.json"
        write(values_file, values)
        extra = [item for key, value in image.items() for item in ("--set-string", f"image.{key}={value}")]
        gateway = []
        if name == "sandbox":
            for item in sandbox_gateway_files(args.namespace, chart, args.config, values_file, extra, directory):
                gateway += ["-f", str(item)]
        command = ["helm", "upgrade", "--install", name, *chart, "--namespace", args.namespace,
                   "--reset-then-reuse-values", *gateway, "-f", args.config, "-f", str(values_file),
                   *extra, "--wait", "--timeout", args.timeout]
        print(f"Installing runtime add-on {name} (Chart {version})", flush=True)
        run(command, timeout=3600)


def helm_options(arguments):
    # The caller supplies the exact planned upgrade arguments. Only readiness
    # flags absent from `helm template` are dropped for the client-only render.
    result = []
    i = 2
    while i < len(arguments):
        arg = arguments[i]
        if arg in ("--wait", "--atomic", "--cleanup-on-fail") or arg.startswith(("--wait=", "--timeout=")):
            i += 1
        elif arg == "--timeout":
            i += 2
        else:
            result.append(arg)
            i += 1
    return result


def render(args):
    profile = read(Path(args.state) / "profile.json")
    entry = profile["releases"][args.release]
    manifest = run(["helm", "template", *helm_options(args.helm_args)])
    if profile.get('commercialDelivery'):
        import yaml
        images = set()

        def collect(value):
            if isinstance(value, dict):
                for key, item in value.items():
                    if key in ('containers', 'initContainers', 'ephemeralContainers') and isinstance(item, list):
                        images.update(container['image'] for container in item if isinstance(container, dict) and isinstance(container.get('image'), str))
                        collect(item)
                    else:
                        collect(item)
            elif isinstance(value, list):
                for item in value:
                    collect(item)

        def check_pull_secret(value, default_hook=False):
            if isinstance(value, dict):
                containers = [container for key in ('containers', 'initContainers', 'ephemeralContainers')
                              for container in value.get(key, []) if isinstance(container, dict)]
                ee_prefix = profile['offlineRegistry'] + '/openbkn-ai-ee/'
                if containers and any(str(c.get('image', '')).startswith(ee_prefix) for c in containers):
                    secret = profile.get('commercialPullSecret')
                    uses_default = value.get('serviceAccountName', 'default') == 'default'
                    if secret and not (default_hook and uses_default) and not any(isinstance(item, dict) and item.get('name') == secret
                                          for item in value.get('imagePullSecrets', [])):
                        raise ValueError(f'{args.release} Chart does not attach the commercial image pull Secret to every EE workload')
                for item in value.values():
                    check_pull_secret(item, default_hook)
            elif isinstance(value, list):
                for item in value:
                    check_pull_secret(item, default_hook)

        for resource in yaml.safe_load_all(manifest):
            collect(resource)
            annotations = (resource or {}).get('metadata', {}).get('annotations', {})
            check_pull_secret(resource, bool(annotations.get('helm.sh/hook')))
        prefix = profile['offlineRegistry'] + '/'
        if any(not image.startswith(prefix) for image in images):
            raise ValueError(f'{args.release} renders images outside the offline registry; configure all dependencies through --commercial-values')
        desired = entry.get('values', {}).get('image', {})
        if all(key in desired for key in ('registry', 'repository', 'tag')):
            expected = f"{desired['registry']}/{desired['repository']}:{desired['tag']}"
            if expected not in images:
                raise ValueError(f'{args.release} Chart does not render the locked delivery image')
        write(Path(args.state) / f'{args.release}.images.json', sorted(images))
    if any(marker not in manifest for marker in entry.get("requiredManifestStrings", [])):
        raise ValueError(f"{args.release} Chart does not implement the required runtime configuration; update the platform Chart")


def patch_env(args):
    directory = Path(args.state)
    entry = read(directory / "profile.json")["releases"][args.release]
    path = directory / f"{args.release}.deployment.json"
    if not path.exists() or not entry.get("workload"):
        return
    original = read(path)
    desired = envs(read(directory / f"{args.release}.values.json").get("extraEnv", []))
    containers = original["spec"]["template"]["spec"]["containers"]
    index = next(i for i, c in enumerate(containers) if c["name"] == entry["workload"]["container"])
    current = envs(containers[index].get("env", []))
    for name in entry.get("removeEnv", []):
        current.pop(name, None)
    current.update(desired)
    updated = list(current.values())
    if updated == containers[index].get("env", []):
        return
    patch = [{"op": "test", "path": "/metadata/resourceVersion", "value": original["metadata"]["resourceVersion"]}, {"op": "add", "path": f"/spec/template/spec/containers/{index}/env", "value": updated}]
    patch_file = directory / f"{args.release}.patch.json"
    write(patch_file, patch)
    run(["kubectl", "patch", "deployment", entry["workload"]["name"], "-n", args.namespace, "--type=json", "--patch-file", str(patch_file)])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("prepare", "apply", "render", "patch-env", "install-addons"):
        command = commands.add_parser(name)
        command.add_argument("--state", required=True)
        command.add_argument("--namespace", default="openbkn")
        if name == "prepare":
            command.add_argument("--commercial", action="store_true")
            command.add_argument("--profile", default="")
            command.add_argument("--version", required=True)
            command.add_argument("--releases", nargs="+", required=True)
            command.add_argument("--chart-version", action="append", dest="chart_versions", default=[])
            command.add_argument("--latest-branch", default="")
            command.add_argument("--image-tag", default="")
        if name == "install-addons":
            command.add_argument("--config", required=True)
            command.add_argument("--charts-dir", default="")
            command.add_argument("--profile", default="")
            command.add_argument("--latest-branch", default="")
            command.add_argument("--image-tag", default="")
            command.add_argument("--offline-registry", default="")
            command.add_argument("--timeout", default="900s")
        if name in ("render", "patch-env"):
            command.add_argument("--release", required=True)
        if name == "render":
            command.add_argument("helm_args", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if hasattr(args, "helm_args") and args.helm_args[:1] == ["--"]:
        args.helm_args = args.helm_args[1:]
    try:
        {"prepare": prepare, "apply": apply, "render": render, "patch-env": patch_env, "install-addons": install_addons}[args.command](args)
    except (ValueError, KeyError, TypeError, OSError, subprocess.TimeoutExpired):
        # Deliberately do not include exception payloads: JSON/parser/transport
        # errors may contain key material. Known validation messages are safe.
        error = sys.exc_info()[1]
        if type(error) is ValueError and not isinstance(error, json.JSONDecodeError):
            print(str(error), file=sys.stderr)
        else:
            print("Runtime profile validation failed; inspect its configuration and restore existing keys", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
