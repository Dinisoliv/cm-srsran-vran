-- Mac launcher for the Lima VM "srsran": starts it, which opens the desktop window.
-- Build:  osacompile -o ~/Applications/srsRAN\ VM.app vm/srsRAN-VM.applescript
set limactl to "/opt/homebrew/bin/limactl"
set vmStatus to do shell script limactl & " list srsran --format '{{.Status}}'"
if vmStatus is "Running" then
	display notification "Already running." with title "srsRAN VM"
else
	display notification "Starting (about 1 to 2 minutes)..." with title "srsRAN VM"
	try
		do shell script limactl & " start srsran > /tmp/srsran-vm-start.log 2>&1"
		display notification "Ready." with title "srsRAN VM"
	on error
		display alert "srsRAN VM failed to start" message "See /tmp/srsran-vm-start.log"
	end try
end if
