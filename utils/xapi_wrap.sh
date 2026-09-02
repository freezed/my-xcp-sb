#!/bin/sh
set -uo pipefail
IFS=$'\n\t'

# xapi_wrap.sh :
# Manipulate XCP-ng objects with `xe`, the XAPI CLI
# See: https://docs.xcp-ng.org/appendix/cli_reference
#

# List of required commands
REQUIRED_COMMANDS=(date xe)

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
   printf "Syntax: ${0##*/} [\055hc]\n"
   printf "Options:\n"
   printf "\055h              Print this help.\n"
   printf "\055c              Show pool context (no changes)\n"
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

# Parse option
while getopts "ch" option; do
   case $option in
      c) show_pool_context ;;
      h) help ;;
   esac
done