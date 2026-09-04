#!/bin/sh
set -uo pipefail
IFS=$'\n\t'

# xapi_wrap.sh :
# Manipulate XCP-ng objects with `xe`, the XAPI CLI
# See: https://docs.xcp-ng.org/appendix/cli_reference
#
# TODO: manage SSH hostnames & VM 'name-label'
#

unset vm_name
unset rebooted_vm_name

# List of required commands
REQUIRED_COMMANDS=(date ssh xe)

log_this()
{
   log_message=$1
   log_context="SCRIPT"
   log_level="INFO"

   if [[ "$#" -gt 1 ]]; then
      if [[ "$#" -gt 1 ]]; then log_context=$2; fi
      if [[ "$#" -gt 2 ]]; then log_level=$3; fi
   fi

   printf "$(date --utc "+%Y/%m/%d %H:%M:%S UTC") | ${log_level} | ${log_context}\t | ${log_message}\n"
}

help()
{
   printf "This is a xe (XAPI CLI) wrapper, to ease spiking, discovery and testing.\n\n"
   printf "It’s not intended to be used in a production environment, proceed with caution.\n\n"
   printf "/!\ SSH command will use VM 'name-label' as hostname /!\\ \n\n"
   printf "Syntax: ${0##*/} [\055hc] [\055m <VM_NAME>] [\055r <VM_NAME>]\n"
   printf "Options:\n"
   printf "\055h              Print this help.\n"
   printf "\055c              Show pool context (no changes)\n"
   printf "\055m <VM_NAME>    Show VM context (no changes)\n"
   printf "\055r <VM_NAME>    Change VDI param-name to «reset», write data, reboot and rollback\n"
   exit
}

run_pre_check ()
{
   for req_cmd in ${REQUIRED_COMMANDS[*]};do
     if ! command -v ${req_cmd} >/dev/null 2>&1; then
         log_this "Required commands is not available: ${req_cmd}\n" "PRE-CHECK" "ERROR"
         exit 1
     fi
   done
}

show_pool_context ()
{
   run_pre_check
   my_HOSTS=$(xe host-list params=name-label --minimal)
   my_POOL=$(xe pool-list params=name-label --minimal)
   my_VMS=$(xe vm-list is-a-snapshot=false params=name-label --minimal)

   log_this "All required command available" "POOL"
   log_this "Host avail: ${my_HOSTS}" "POOL"
   log_this "VM avail: ${my_VMS}" "POOL"
   exit
}

show_vm_context ()
{
   log_this "Fetching context…" "VM"

   VM_ID=$(xe vm-list name-label=${vm_name} --minimal)
   LST_SNP=$(xe snapshot-list snapshot-of=${VM_ID} children=${VM_ID} --minimal)
   VDI_ID=$(xe vbd-list vm-uuid=${VM_ID} empty=false params=vdi-uuid --minimal)
   SR_ID=$(xe vdi-list uuid=${VDI_ID} params=sr-uuid --minimal)
   vdi_param_on_boot=$(xe vdi-param-get uuid=${VDI_ID} param-name=on-boot --minimal)
   files_list=$(ssh ${vm_name} -- ls  | tr '\n' ',')

   log_this "Objects related: LST_SNP ${LST_SNP}|SR_ID ${SR_ID}|VDI_ID ${VDI_ID}|VM_ID ${VM_ID}" "VM"
   log_this "VDI on-boot config is: ${vdi_param_on_boot}" "VM"
   log_this "File present: ${files_list}" "VM"
}

set_vdi_param ()
{
   show_vm_context $vm_name
   xe vm-shutdown uuid=${VM_ID}

   log_this "Shuting down ${vm_name}…" "VDI"
   xe vdi-param-set uuid=${VDI_ID} on-boot=reset
   vdi_param_on_boot=$(xe vdi-param-get uuid=${VDI_ID} param-name=on-boot --minimal)

   log_this "VDI on-boot config is now: ${vdi_param_on_boot}" "VDI"
   log_this "Starting ${vm_name}…" "VDI"
   xe vm-start uuid=${VM_ID}
   until ssh -o LogLevel=QUIET ${vm_name} true; do sleep 1; done

   vm_uptime=$(ssh ${vm_name} -- uptime)
   log_this "${vm_name} is up ${vm_uptime}" "VDI"
}

rollback_vdi_param ()
{
   xe vm-shutdown uuid=${VM_ID}

   log_this "Shuting down ${vm_name}…" "RBACK"
   xe vdi-param-set uuid=${VDI_ID} on-boot=persist
   vdi_param_on_boot=$(xe vdi-param-get uuid=${VDI_ID} param-name=on-boot --minimal)

   log_this "VDI on-boot config is now: ${vdi_param_on_boot}" "RBACK"
   log_this "Starting ${vm_name}…" "RBACK"
   xe vm-start uuid=${VM_ID}
   until ssh -o LogLevel=QUIET ${vm_name} true; do sleep 1; done

   vm_uptime=$(ssh ${vm_name} -- uptime)
   log_this "${vm_name} is up ${vm_uptime}" "RBACK"
}

write_data ()
{
   ssh ${vm_name} -- dd if=/dev/zero of=dummy-$(date +%Y%m%d-%H%M%S).bin bs=1M count=50 > /dev/null 2>&1
   files_list=$(ssh ${vm_name} -- ls  | tr '\n' ',')
   log_this "File on ${vm_name}: ${files_list}" "DATA"
}

reboot_vm ()
{
   log_this "Rebooting ${vm_name}…"
   xe vm-reboot uuid=${VM_ID}

   until ssh -o LogLevel=QUIET ${vm_name} true; do sleep 1; done

   vm_uptime=$(ssh ${vm_name} -- uptime)
   files_list=$(ssh ${vm_name} -- ls  | tr '\n' ',')

   log_this "${vm_name} is up ${vm_uptime}"
   log_this "File on ${vm_name}: ${files_list}"
}

# Parse option
while getopts "m:r:ch" option; do
   case $option in
      c) show_pool_context ;;
      m) vm_name=${OPTARG} ;;
      r) rebooted_vm_name=${OPTARG} ;;
      h) help ;;
   esac
done

run_pre_check

if [[ -v vm_name ]]; then
   show_vm_context
   exit

elif [[ -v rebooted_vm_name ]]; then
   vm_name=$rebooted_vm_name
   set_vdi_param
   write_data
   reboot_vm
   rollback_vdi_param
   exit
fi