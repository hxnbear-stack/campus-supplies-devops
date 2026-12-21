"""Render project manifests for a named local Minikube trial without contacting Docker or Kubernetes."""
import argparse
from pathlib import Path
import re

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("run", help="Unique lab identifier, beginning with campus-local-")
parser.add_argument("tag", help="Common tag present on the four local/campus service images")
parser.add_argument("output", type=Path, help="New directory for rendered YAML")
args = parser.parse_args()
if not re.fullmatch(r"campus-local-[a-z0-9][a-z0-9-]{0,31}", args.run):
    parser.error("run must be a portable campus-local-* name")
if not re.fullmatch(r"[a-z0-9][a-z0-9.-]{0,35}", args.tag):
    parser.error("tag must be a local Docker image tag")
args.output.mkdir()
src = Path(__file__).resolve().parent.parent
namespace = (
    "apiVersion: v1\n"
    "kind: Namespace\n"
    "metadata:\n"
    "  name: campus-lab\n"
    f"  labels: {{run: {args.run}}}\n"
)
(args.output / "namespace.yaml").write_text(namespace)
storage = (src / "k8s/storage.yaml").read_text()
before = "metadata: {name: campus-lab-data}"
after = f"metadata: {{name: campus-lab-data, labels: {{run: {args.run}}}}}"
if storage.count(before) != 1:
    raise SystemExit("Expected a single lab PersistentVolume metadata entry")
(args.output / "storage.yaml").write_text(storage.replace(before, after))
for role in ("db", "catalog", "orders", "web"):
    source = (src / f"k8s/{role}.yaml").read_text()
    image_pattern = rf"(?m)^(\s*image: )PREFIX-{role}:TAG$"
    image = f"local/campus-{role}:{args.tag}"
    output, count = re.subn(image_pattern, rf"\g<1>{image}\n          imagePullPolicy: Never", source)
    if count != (2 if role == "db" else 1):
        raise SystemExit(f"Unexpected image entries in {role} manifest")
    if re.search(r"PREFIX|:TAG", output):
        raise SystemExit(f"Unresolved image in {role} manifest")
    (args.output / f"{role}.yaml").write_text(output)
for source, target in (("k8s/hpa.yaml", "hpa.yaml"), ("monitoring/scrape.yaml", "scrape.yaml")):
    (args.output / target).write_bytes((src / source).read_bytes())
print(f"Rendered {args.output} for {args.run} with local-only service images")
