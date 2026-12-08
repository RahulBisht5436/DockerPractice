# Removes only resources labelled week04-lab=true (containers first, then networks).
$containers = docker ps -aq --filter label=week04-lab=true
if ($containers) { docker rm -f $containers | Out-Null }
$networks = docker network ls -q --filter label=week04-lab=true
if ($networks) { docker network rm $networks | Out-Null }
'week 04 lab removed'
