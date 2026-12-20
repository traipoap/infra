[load_balance]
%{ for ip in super_nodes ~}
${ ip } ansible_user=${ ssh_username }
%{ endfor ~}

[controlplan]
%{ for ip in master_nodes ~}
${ ip } ansible_user=${ ssh_username }
%{ endfor ~}

[workernode]
%{ for ip in worker_nodes ~}
${ ip } ansible_user=${ ssh_username }
%{ endfor ~}

[kubernetes_cluster:children]
controlplan
workernode