#!/usr/bin/perl
use strict;
use warnings;
use LWP::UserAgent;
use URI::Escape qw(uri_escape);
use POSIX qw(strftime);

my $config_file = '/etc/dynu-update.conf';
my %config;

# 1. Parse Configuration File
open(my $cfg_fh, '<', $config_file) or die "Cannot open config file $config_file: $!\n";
while (my $line = <$cfg_fh>) {
    chomp $line;
    $line =~ s/^\s+|\s+$//g;              # Trim leading/trailing whitespace
    next if $line eq '' || $line =~ /^#/; # Skip empty lines and comments
    if ($line =~ /^([^=]+)=(.*)$/) {
        my ($key, $val) = ($1, $2);
        $key =~ s/^\s+|\s+$//g;
        $val =~ s/^\s+|\s+$//g;
        $config{$key} = $val;
    }
}
close($cfg_fh);

my $hostname   = $config{'hostname'}   or die "Missing 'hostname' in config\n";
my $password   = $config{'password'}   or die "Missing 'password' in config\n";
my $interface  = $config{'interface'}  || 'wlo1';
my $cache_file = $config{'cache_file'} || '/var/log/dynu_last_ip.txt';

sub log_msg {
    my ($msg) = @_;
    my $ts = strftime("%Y-%m-%d %H:%M:%S", localtime);
    print "[$ts] $msg\n";
}

# 2. Get Current Public IPv4 Address (forcing IPv4 socket)
my $ua4 = LWP::UserAgent->new(
    timeout    => 10,
    local_addr => '0.0.0.0', # Forces IPv4 resolution/transport
);

my $ipv4 = '';
for my $url ('https://api.ipify.org', 'https://checkip.amazonaws.com') {
    my $res = $ua4->get($url);
    if ($res->is_success) {
        $ipv4 = $res->decoded_content;
        $ipv4 =~ s/\s+//g;
        last if $ipv4 =~ /^\d{1,3}(\.\d{1,3}){3}$/;
        $ipv4 = '';
    }
}

# 3. Get Permanent Global IPv6 Address (EUI-64, excluding temporary addresses)
my $ipv6 = '';
my @ip_out = `ip -6 addr show dev $interface scope global 2>/dev/null`;
for (my $i = 0; $i < scalar(@ip_out); $i++) {
    if ($ip_out[$i] =~ /inet6\s+([0-9a-fA-F:]+)\/\d+/) {
        my $candidate = $1;
        # Check the current line and the next line for 'temporary' flag
        my $flags = $ip_out[$i] . ($ip_out[$i+1] // '');
        if ($flags !~ /temporary/) {
            $ipv6 = $candidate;
            last;
        }
    }
}

if (!$ipv4 && !$ipv6) {
    log_msg("Error: Could not retrieve either IPv4 or IPv6 address.");
    exit 1;
}

# 4. Compare Against Cached Values
my $prev_ips = '';
if (-e $cache_file && open(my $in_fh, '<', $cache_file)) {
    $prev_ips = <$in_fh> // '';
    chomp $prev_ips;
    close($in_fh);
}

my $new_ips = "$ipv4|$ipv6";
if ($new_ips eq $prev_ips) {
    exit 0; # No changes detected
}

# 5. Send Update to Dynu API
my $ua = LWP::UserAgent->new(timeout => 15);
my $api_url = sprintf(
    "https://api.dynu.com/nic/update?hostname=%s&myip=%s&myipv6=%s&password=%s",
    uri_escape($hostname),
    uri_escape($ipv4),
    uri_escape($ipv6),
    uri_escape($password)
);

my $response = $ua->get($api_url);
if ($response->is_success) {
    my $body = $response->decoded_content;
    $body =~ s/^\s+|\s+$//g;
    if ($body =~ /(good|nochg)/) {
        log_msg("Dynu update success for $hostname. IPv4: $ipv4 | IPv6: $ipv6 (Response: $body)");
        if (open(my $out_fh, '>', $cache_file)) {
            print $out_fh "$new_ips\n";
            close($out_fh);
        }
    } else {
        log_msg("Dynu API rejected update! Response: $body");
        exit 1;
    }
} else {
    log_msg("HTTP Error contacting Dynu API: " . $response->status_line);
    exit 1;
}