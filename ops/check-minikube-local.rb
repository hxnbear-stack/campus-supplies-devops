require 'yaml'

destination = ARGV.fetch(0)
run = ARGV.fetch(1)
tag = ARGV.fetch(2)
def documents(directory, name)
  YAML.load_stream(File.read(File.join(directory, "#{name}.yaml")))
end
def require_condition(condition, label)
  raise "FAIL #{label}" unless condition
end

namespace, = documents(destination, 'namespace')
volume, claim = documents(destination, 'storage')
require_condition(namespace.dig('metadata', 'labels', 'run') == run, 'namespace ownership')
require_condition(volume.dig('metadata', 'labels', 'run') == run, 'volume ownership')
require_condition(claim.dig('spec', 'volumeName') == volume.dig('metadata', 'name'), 'static claim binding')
require_condition(volume.dig('spec', 'claimRef', 'namespace') == namespace.dig('metadata', 'name'), 'claim namespace')
require_condition(volume.dig('spec', 'persistentVolumeReclaimPolicy') == 'Retain', 'volume retains data before profile teardown')

%w[db catalog orders web].each do |role|
  service, deployment = documents(destination, role)
  pod = deployment.dig('spec', 'template', 'spec')
  containers = pod.fetch('containers') + pod.fetch('initContainers', [])
  containers.each do |container|
    require_condition(container['image'] == "local/campus-#{role}:#{tag}", "#{role} local image")
    require_condition(container['imagePullPolicy'] == 'Never', "#{role} never pulls from registry")
  end
  require_condition(service.dig('spec', 'selector') == deployment.dig('spec', 'selector', 'matchLabels'), "#{role} service selector")
end

hpa, = documents(destination, 'hpa')
require_condition(hpa.dig('spec', 'scaleTargetRef', 'name') == 'web', 'HPA target')
require_condition(hpa.dig('spec', 'metrics', 0, 'resource', 'target', 'averageUtilization') == 55, 'HPA CPU target')
monitor, = documents(destination, 'scrape')
require_condition(monitor.dig('metadata', 'labels', 'release') == 'campus', 'monitor release selector')
overlay, = documents('monitoring', 'local-values')
require_condition(overlay.dig('grafana', 'service', 'type') == 'ClusterIP', 'private Grafana service')
puts 'PASS rendered namespace/PV ownership, static PV/PVC linkage, four local images and DB init image with Never pull, service selectors, HPA target, PodMonitor selector and ClusterIP Grafana values'
puts 'Evidence limited to local YAML parsing and cross-reference checks. Kubernetes admission, Helm rendering and runtime are pending.'
