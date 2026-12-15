CONFIGURE HANMOTO

Save the profiles from your deployment operator in
${XDG_CONFIG_HOME:-$HOME/.config}/hanmoto/config.yaml. Set server to the
name of your default deployment. A browser sign-in profile includes the
issuer URL, public client ID and exact registered loopback callback.

  server: staging
  servers:
    - name: staging
      endpoint: https://docs.example.org
      issuer: https://identity.example.org
      client-id: hanmoto-cli
      redirect-uri: http://127.0.0.1:18765/callback

CHECK AND SELECT A DEPLOYMENT

Put global options before the command. Each --config PATH adds a YAML
file after the personal file. A later servers list replaces the earlier
list. Environment values override the files, followed by command-line
settings in the order supplied.

  hanmoto --check-config
  hanmoto --config ./profiles.yaml --explain-config
  hanmoto --server staging list

PERSONAL SIGN-IN

The first management command for a browser-enabled profile opens the
browser. Sign in with your deployment account. On Linux, use a desktop
browser and an unlocked Secret Service session. Clear the saved login
to switch accounts.

  hanmoto --server staging auth logout

TOKEN FILES

Use an explicit token file for a profile without browser sign-in or
when supplying a direct endpoint. Clear ambient HANMOTO_TOKEN,
HANMOTO_TOKEN_FILE and HANMOTO_ENDPOINT before using a named profile.

  hanmoto --server staging --token-file /path/to/token list
  hanmoto --endpoint https://docs.example.org --token-file /path/to/token list
