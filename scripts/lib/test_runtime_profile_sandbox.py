#!/usr/bin/env python3
# Copyright openbkn.ai
#
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.

"""The Enterprise sandbox add-on gets the same REST gateway discovery as a core release."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import runtime_profile

SERVICES = {"items": [{
    "metadata": {"name": "edge", "namespace": "gateway"},
    "spec": {"selector": {"app": "edge"}, "ports": [{"name": "http", "port": 80, "targetPort": "http"}]},
}]}


def fake_run(installed=False, base_url="", services_readable=True):
    calls = []

    def run(command, payload=None, timeout=180):
        calls.append(command)
        if command[:2] == ["helm", "list"]:
            return "sandbox\n" if installed else ""
        if command[:3] == ["helm", "get", "values"]:
            return json.dumps({"controlPlane": {"env": {"BKN_BASE_URL": "http://operator:80"}}})
        if command[:2] == ["helm", "template"]:
            return '  BKN_BASE_URL: "%s"\n' % base_url
        if command[:3] == ["kubectl", "get", "services"]:
            if not services_readable:
                raise ValueError("kubectl get failed")
            return json.dumps(SERVICES)
        if command[:3] == ["kubectl", "get", "nodes"] or command[:3] == ["kubectl", "get", "pods"]:
            return "{}"
        raise AssertionError(command)

    return run, calls


class SandboxAddonGatewayTest(unittest.TestCase):
    def files(self, **kwargs):
        run, calls = fake_run(**kwargs)
        with tempfile.TemporaryDirectory() as directory, patch.object(runtime_profile, "run", run):
            directory = Path(directory)
            files = runtime_profile.sandbox_gateway_files(
                "ns", ["chart.tgz"], "config.yaml", directory / "sandbox.addon.values.json", [], directory)
            contents = [json.loads(path.read_text()) for path in files]
            return [path.name for path in files], contents, calls

    def test_fresh_install_discovers_the_gateway(self):
        names, contents, _ = self.files()
        self.assertEqual(names, ["sandbox.gateway.json", "sandbox.preserved.json"])
        self.assertEqual(contents[0]["controlPlane"]["gateway"]["baseURL"], "http://edge.gateway.svc:80")
        self.assertTrue(contents[0]["networkPolicy"]["gateway"]["enabled"])
        self.assertEqual(contents[1], {})

    def test_an_explicit_origin_is_kept_and_no_rule_is_guessed(self):
        names, contents, _ = self.files(installed=True, base_url="http://operator:80")
        self.assertEqual(names, ["sandbox.preserved.json"])
        self.assertEqual(contents[0]["controlPlane"]["env"]["BKN_BASE_URL"], "http://operator:80")

    def test_an_explicit_ingress_origin_still_gets_the_egress_rule(self):
        # foundry#3368: an explicit origin skipped discovery and left the rule disabled.
        names, contents, _ = self.files(base_url="http://edge.gateway.svc:80")
        self.assertEqual(names, ["sandbox.gateway.json", "sandbox.preserved.json"])
        gateway = contents[0]
        self.assertTrue(gateway["networkPolicy"]["gateway"]["enabled"])
        self.assertEqual(gateway["networkPolicy"]["gateway"]["namespace"], "gateway")
        self.assertNotIn("baseURL", gateway["controlPlane"]["gateway"])

    def test_an_unreadable_service_list_does_not_stop_an_explicit_origin(self):
        with patch("sys.stderr"):
            names, _, _ = self.files(base_url="http://edge.gateway.svc:80", services_readable=False)
        self.assertEqual(names, ["sandbox.preserved.json"])


if __name__ == "__main__":
    unittest.main()
