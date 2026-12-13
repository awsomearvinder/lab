"""Example PyScript for firefly.

The pyscript component (pinned in pkgs/pyscript.nix) loads every *.py file it
finds under <config>/pyscript -- on this host that is /data/pyscript. This file
lives in the repo at firefly/pyscript/ and is copied into /data/pyscript each
time Home Assistant starts (see the ExecStartPre rule in configuration.nix), so
edit it here and deploy rather than editing /data directly.

Import policy: allow_all_imports is left false, so only a small whitelist of
modules can be imported (datetime, time, json, math, statistics, ...; see
ALLOWED_IMPORTS in the component's const.py). `log` and the decorators are
built into every script, no import needed.
"""

import datetime


@time_trigger("startup")
def greet_on_startup():
    now = datetime.datetime.now()
    log.info(f"[pyscript] firefly example: Home Assistant is up at {now:%Y-%m-%d %H:%M:%S}")


@service
def hello_world(name: str = "world"):
    """Log a greeting.

    Try it from Developer tools -> Actions with action `pyscript.hello_world`
    and data {name: "<someone>"}.
    """
    log.info(f"[pyscript] hello {name} -- called via the pyscript.hello_world service")
