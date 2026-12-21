require 'yaml'
require 'json'
def check(condition)
  raise "failed at #{caller.first}" unless condition
end
def docs(path)
  YAML.load_stream(File.read(path))
end
roles=%w[web catalog orders db]
roles.each do |role|
  svc, dep=docs("k8s/#{role}.yaml")
  pod=dep.dig("spec","template")
  container=pod.dig("spec","containers",0)
  check(svc['kind']=='Service' && dep['kind']=='Deployment')
  check(svc.dig('spec','selector')==dep.dig('spec','selector','matchLabels'))
  check(pod.dig('metadata','labels','app')==role)
  check(container['image']=="PREFIX-#{role}:TAG")
  check(container.dig('ports',0,'name')==svc.dig('spec','ports',0,'targetPort'))
  check(File.read("app/#{role}/Dockerfile").include?("ROLE=#{role} "))
  check(container.dig('resources','requests','cpu')=='100m')
end
pv,pvc=docs('k8s/storage.yaml')
check(pv.dig('metadata','name')==pvc.dig('spec','volumeName'))
check(docs('k8s/hpa.yaml').first.dig('spec','scaleTargetRef','name')=='web')
check(docs('monitoring/scrape.yaml').first.dig('spec','selector','matchLabels','suite')=='campus')
check(docs('monitoring/values.yaml').first.dig('grafana','enabled'))
check(JSON.parse(File.read('monitoring/dashboard.json'))['panels'].size==10)
puts 'PASS YAML parsing, service selectors, named ports, images, CPU, PV binding, HPA target, monitor selector, Grafana flag and panel count'
