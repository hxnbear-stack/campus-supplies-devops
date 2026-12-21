import json
metrics=[
 ('CPU cores','sum by(pod)(rate(container_cpu_usage_seconds_total{NS,container!="",container!="POD"}[1m]))','short'),
 ('Working memory','sum by(pod)(container_memory_working_set_bytes{NS,container!="",container!="POD"})','bytes'),
 ('Running pods','sum(kube_pod_status_phase{NS,phase="Running"})','short'),
 ('Ready replicas','kube_deployment_status_replicas_available{NS}','short'),
 ('Restarts','kube_pod_container_status_restarts_total{NS}','short'),
 ('Pod ready','kube_pod_status_ready{NS,condition="true"}','short'),
 ('Requests per second','sum by(pod)(rate(lab_requests_total{NS}[1m]))','reqps'),
 ('Mean response time','rate(lab_duration_seconds_total{NS}[1m])/rate(lab_requests_total{NS}[1m])','s'),
 ('Errors per second','rate(lab_errors_total{NS}[1m])','reqps'),
 ('Desired replicas','kube_horizontalpodautoscaler_status_desired_replicas{NS}','short')]
panels=[]
for i,(title,expr,unit) in enumerate(metrics):
    panels.append(dict(id=i+1,title=title,type='timeseries',gridPos=dict(x=i%2*12,y=i//2*8,w=12,h=8),
        targets=[dict(refId='A',expr=expr.replace('NS','namespace="campus-lab"'))],
        fieldConfig=dict(defaults=dict(unit=unit),overrides=[])))
print(json.dumps(dict(title='Campus reservations',uid='campus-lab',schemaVersion=38,refresh='10s',panels=panels),indent=2))
