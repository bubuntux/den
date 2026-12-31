{ lib, ... }:
let
  # LibreWolf-style hardening. Delivered via per-profile `settings` (user.js),
  # which has no policy allowlist; capabilities without clean prefs live in
  # `policies` below.

  # Tier 1 — clean new-tab page, no sponsored/Pocket/recommendation content.
  annoyances = {
    "browser.discovery.enabled" = false;
    "browser.newtabpage.activity-stream.feeds.section.topstories" = false;
    "browser.newtabpage.activity-stream.asrouter.userprefs.cfr.features" = false;
    "browser.newtabpage.activity-stream.asrouter.userprefs.cfr.addons" = false;
    "browser.topsites.contile.enabled" = false;
    "extensions.htmlaboutaddons.recommendations.enabled" = false;
    "extensions.getAddons.showPane" = false;
    "browser.preferences.moreFromMozilla" = false;
    "browser.vpn_promo.enabled" = false;
    "browser.newtabpage.activity-stream.showSponsored" = false;
    "browser.newtabpage.activity-stream.showSponsoredTopSites" = false;
  };

  # Tier 1 — no background phone-home to Mozilla, no default-browser nag, no crash auto-submit.
  connectivity = {
    "network.connectivity-service.enabled" = false;
    "network.captive-portal-service.enabled" = false;
    "browser.shell.checkDefaultBrowser" = false;
    "dom.private-attribution.submission.enabled" = false;
    "browser.crashReports.unsubmittedCheck.autoSubmit2" = false;
  };

  # Tier 1 — privacy-friendly geolocation provider, no region tracking.
  geolocation = {
    "geo.provider.network.url" = "https://api.beacondb.net/v1/geolocate";
    "geo.provider.use_geoclue" = false;
    "browser.region.network.url" = "";
    "browser.region.update.enabled" = false;
  };

  # Tier 2 (low risk) — no prefetch/speculative connections, trimmed referer, query stripping.
  netPrivacy = {
    "network.prefetch-next" = false;
    "network.dns.disablePrefetch" = true;
    "network.http.speculative-parallel-limit" = 0;
    "browser.places.speculativeConnect.enabled" = false;
    "browser.urlbar.speculativeConnect.enabled" = false;
    "network.http.referer.XOriginTrimmingPolicy" = 2;
    "privacy.query_stripping.enabled" = true;
    "privacy.query_stripping.strip_list" =
      "gclid dclid fbclid mc_eid mc_cid twclid yclid __s igshid utm_source utm_medium utm_campaign utm_term utm_content";
  };

  # Tier 2 (low risk) — strict tracking protection, container tabs,
  # HTTPS-only (public only; local/LAN not force-upgraded), punycode display.
  trackingProtection = {
    "browser.contentblocking.category" = "strict";
    "privacy.userContext.enabled" = true;
    "privacy.userContext.ui.enabled" = true;
    "dom.security.https_only_mode" = true;
    "network.IDN_show_punycode" = true;
  };

  # Tier 2 (low risk) — no WebRTC/DNS leaks when proxying.
  webrtcDns = {
    "media.peerconnection.ice.proxy_only_if_behind_proxy" = true;
    "network.proxy.socks_remote_dns" = true;
  };

  # Tier 3 — TLS and cert hardening.
  tlsHardening = {
    "security.OCSP.enabled" = 0;
    "security.OCSP.require" = false;
    "security.ssl.require_safe_negotiation" = true;
    "security.tls.enable_0rtt_data" = false;
    "security.cert_pinning.enforcement_level" = 2;
    "security.pki.crlite_mode" = 2;
    "security.remote_settings.crlite_filters.enabled" = true;
  };

  # No built-in password manager / autofill (Sync off = DisableFirefoxAccounts policy).
  noPasswordManager = {
    "signon.rememberSignons" = false;
    "signon.autofillForms" = false;
    "signon.formlessCapture.enabled" = false;
    "extensions.formautofill.addresses.enabled" = false;
    "extensions.formautofill.creditCards.enabled" = false;
  };

  # No search/URL-bar suggestions (no keystrokes sent while typing).
  noSearchSuggestions = {
    "browser.search.suggest.enabled" = false;
    "browser.urlbar.suggest.searches" = false;
    "browser.urlbar.quicksuggest.enabled" = false;
    "browser.urlbar.trending.featureGate" = false;
    "browser.urlbar.weather.featureGate" = false;
  };

  # Lighter fingerprinting protection (blocks known FP scripts without RFP's
  # forced light theme / fixed window / UTC side effects).
  fingerprinting = {
    "privacy.fingerprintingProtection" = true;
    "privacy.fingerprintingProtection.pbmode" = true;
  };

  # Block audio+video autoplay; a click is required to start media.
  media = {
    "media.autoplay.default" = 5;
    "media.autoplay.blocking_policy" = 2;
    # Off by default in release builds; without it libcamera-only cameras
    # (zuko's IPU6) never show up.
    "media.webrtc.camera.allow-pipewire" = true;
  };

  # No JavaScript execution inside the built-in PDF viewer.
  pdf = {
    "pdfjs.enableScripting" = false;
  };

  # Defer DNS to the system/VPN resolver; browser DoH explicitly off
  # (mode 5 also blocks Mozilla's automatic DoH rollout).
  dns = {
    "network.trr.mode" = 5;
  };

  # Disable AI/ML feature toggles. Belt-and-suspenders alongside the AIControls
  # policy below, which is the authoritative locked kill switch.
  ai = {
    "browser.ml.enable" = false;
    "browser.ml.chat.enabled" = false;
    "browser.ml.chat.menu" = false;
    "browser.ml.chat.shortcuts" = false;
    "browser.ml.chat.shortcuts.custom" = false;
    "browser.ml.chat.sidebar" = false;
    "browser.ml.linkPreview.enabled" = false;
    "browser.tabs.groups.smart.enabled" = false;
    "browser.tabs.groups.smart.userEnabled" = false;
    "pdfjs.enableAltText" = false;
    "pdfjs.enableAltTextModelDownload" = false;
    "extensions.ui.mlmodel.hidden" = true;
    "browser.preferences.aiControls" = false;
  };

  # Firefox Home layout: usage-based shortcut tiles, 2 rows, no weather widget.
  homeLayout = {
    "browser.newtabpage.activity-stream.feeds.topsites" = true;
    "browser.newtabpage.activity-stream.topSitesRows" = 2;
    "browser.newtabpage.activity-stream.showWeather" = false;
  };

  toolbarLayout = {
    "browser.uiCustomization.state" = builtins.toJSON {
      placements = {
        widget-overflow-fixed-list = [ ];
        unified-extensions-area = [
          "_testpilot-containers-browser-action"
          "leechblockng_proginosko_com-browser-action"
          "ublock0_raymondhill_net-browser-action"
          "myallychou_gmail_com-browser-action"
          "sponsorblocker_ajay_app-browser-action"
          "_contain-facebook-browser-action"
        ];
        nav-bar = [
          "sidebar-button"
          "back-button"
          "forward-button"
          "stop-reload-button"
          "customizableui-special-spring1"
          "vertical-spacer"
          "urlbar-container"
          "new-tab-button"
          "customizableui-special-spring2"
          "downloads-button"
          "fxa-toolbar-menu-button"
          "unified-extensions-button"
          "reset-pbm-toolbar-button"
          "78272b6fa58f4a1abaac99321d503a20_proton_me-browser-action"
        ];
        toolbar-menubar = [ "menubar-items" ];
        TabsToolbar = [
          "tabbrowser-tabs"
          "customizableui-special-spring3"
          "alltabs-button"
        ];
        vertical-tabs = [ ];
        PersonalToolbar = [ "personal-bookmarks" ];
      };
      seen = [
        "save-to-pocket-button"
        "developer-button"
        "reset-pbm-toolbar-button"
        "screenshot-button"
        "myallychou_gmail_com-browser-action"
        "sponsorblocker_ajay_app-browser-action"
        "_testpilot-containers-browser-action"
        "_contain-facebook-browser-action"
        "ublock0_raymondhill_net-browser-action"
        "78272b6fa58f4a1abaac99321d503a20_proton_me-browser-action"
        "leechblockng_proginosko_com-browser-action"
      ];
      dirtyAreaCache = [
        "nav-bar"
        "vertical-tabs"
        "PersonalToolbar"
        "toolbar-menubar"
        "TabsToolbar"
        "unified-extensions-area"
      ];
      currentVersion = 28;
      newElementCount = 5;
    };
  };

  # Fallback font lists (Stylix sets the primary font.name.*.x-western prefs).
  fonts = {
    "font.name-list.sans-serif.x-western" = "Roboto, Noto Sans, FiraCode Nerd Font Propo";
    "font.name-list.serif.x-western" = "Noto Serif, FiraCode Nerd Font Propo";
    "font.name-list.monospace.x-western" = "JetBrainsMono Nerd Font, FiraCode Nerd Font";
    "font.name-list.sans-serif.x-unicode" = "Roboto, Noto Sans, FiraCode Nerd Font Propo";
    "font.name-list.serif.x-unicode" = "Noto Serif, FiraCode Nerd Font Propo";
    "font.name-list.monospace.x-unicode" = "JetBrainsMono Nerd Font, FiraCode Nerd Font";
  };

  hardenedSettings =
    annoyances
    // connectivity
    // geolocation
    // netPrivacy
    // trackingProtection
    // webrtcDns
    // tlsHardening
    // noPasswordManager
    // noSearchSuggestions
    // fingerprinting
    // media
    // pdf
    // dns
    // ai
    // homeLayout
    // toolbarLayout
    // fonts;

  # -- LeechBlock NG ----------------------------------------------------------
  # Shipped through the 3rdparty policy, which Firefox surfaces to the add-on as
  # `storage.managed`. LeechBlock copies that over its local storage on every
  # background-script start (`checkManagedStorage`), so these values are
  # enforced rather than seeded: edits made in its own UI are undone on the next
  # wake.

  everyDay = builtins.genList (_: true) 7;

  # LeechBlock matches URLs against the compiled `blockRE<N>` and recompiles it
  # from `sites<N>` only when its options page is saved, so a managed site list
  # shipped without one blocks nothing. Mirrors `getRegExpSites` /
  # `patternToRegExp` (common.js) for plain domains and `*`, with
  # `matchSubdomains` on.
  blockRegExp =
    sites:
    let
      sitePattern =
        site:
        if site == "*" then
          ".*"
        else
          "([^/]*\\.)?${builtins.replaceStrings [ "." ] [ "\\." ] (lib.removePrefix "www." site)}";
    in
    "^(https?|file):\\/+([\\w:]+@)?(" + lib.concatMapStringsSep "|" sitePattern sites + ")";

  mkLeechblockSettings =
    blockSets:
    let
      anyOverride = builtins.any (opts: opts.allowOverride) blockSets;
    in
    {
      numSets = toString (builtins.length blockSets);
      matchSubdomains = true;
      # A set with no time limit counts down to the start of its next blocking
      # window instead, so without a ceiling its timer is on screen all day.
      timerMaxHours = "1";
      # Stops the per-second sweep refreshing `tab.audible` for background tabs,
      # so a set that ever turns on countAudio would undercount.
      processActiveTabs = true;
      # Temporary override: at most twice a day, each behind a fresh random
      # 32-character code (`ora` 2). With `orm` blank the override page asks for
      # the duration, so a holiday can take the whole day.
      orm = "";
      orln = if anyOverride then "2" else "0";
      orlp = "86400";
      ora = "2";
    }
    // lib.mergeAttrsList (
      lib.imap1 (set: opts: {
        "setName${toString set}" = opts.setName;
        "sites${toString set}" = lib.concatStringsSep " " opts.sites;
        "blockRE${toString set}" = blockRegExp opts.sites;
        "times${toString set}" = opts.times;
        "limitMins${toString set}" = opts.limitMins;
        "limitPeriod${toString set}" = opts.limitPeriod;
        "days${toString set}" = opts.days;
        # Off by default, and then a page already open when the window opens or
        # the budget runs out stays usable until the next navigation.
        "activeBlock${toString set}" = true;
        "allowOverride${toString set}" = opts.allowOverride;
      }) blockSets
    );

  blockSetType = lib.types.submodule {
    options = {
      setName = lib.mkOption {
        type = lib.types.str;
        description = "Display name of the LeechBlock NG block set.";
      };
      sites = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        description = "Domains (or \"*\" for all sites) matched by this block set.";
      };
      times = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Blocking time window in HHMM-HHMM format (empty for no schedule).";
      };
      limitMins = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Allowed minutes per limitPeriod (empty for no budget).";
      };
      limitPeriod = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Budget period in seconds (e.g. \"86400\" for one day).";
      };
      days = lib.mkOption {
        type = lib.types.listOf lib.types.bool;
        default = everyDay;
        description = "Seven-element list indexed from Sunday indicating active days.";
      };
      allowOverride = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this block set can be temporarily overridden.";
      };
    };
  };

  amo = slug: "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
  forcedExtension =
    slug: extra:
    {
      installation_mode = "force_installed";
      install_url = amo slug;
    }
    // extra;

  basePolicies = {
    DisableTelemetry = true;
    DisableFirefoxAccounts = true;
    Certificates.ImportEnterpriseRoots = false;

    # Disable + hard-lock all AI features (authoritative kill switch, FF 149+).
    AIControls = {
      Default = {
        Value = "blocked";
        Locked = true;
      };
      SidebarChatbot = {
        Value = "blocked";
        Locked = true;
      };
      SmartTabGroups = {
        Value = "blocked";
        Locked = true;
      };
      SmartWindow = {
        Value = "blocked";
        Locked = true;
      };
      LinkPreviewKeyPoints = {
        Value = "blocked";
        Locked = true;
      };
      PDFAltText = {
        Value = "blocked";
        Locked = true;
      };
      Translations = {
        Value = "blocked";
        Locked = true;
      };
    };

    OverrideFirstRunPage = "";
    OverridePostUpdatePage = "";
    DisablePocket = true;
    NoDefaultBookmarks = true;
    UserMessaging = {
      WhatsNew = false;
      ExtensionRecommendations = false;
      FeatureRecommendations = false;
      UrlbarInterventions = false;
      MoreFromMozilla = false;
      SkipOnboarding = true;
    };
  };

  defaultExtensions = {
    "uBlock0@raymondhill.net" = forcedExtension "ublock-origin" {
      default_area = "menupanel";
      private_browsing = true;
    };
    "78272b6fa58f4a1abaac99321d503a20@proton.me" = forcedExtension "proton-pass" {
      default_area = "navbar";
      private_browsing = true;
    };
    # Multi-Account Containers: private windows don't use containers.
    "@testpilot-containers" = forcedExtension "multi-account-containers" {
      default_area = "menupanel";
    };
    "sponsorBlocker@ajay.app" = forcedExtension "sponsorblock" {
      default_area = "menupanel";
      private_browsing = true;
    };
    "myallychou@gmail.com" = forcedExtension "youtube-recommended-videos" {
      default_area = "menupanel";
      private_browsing = true;
    };
    "@contain-facebook" = forcedExtension "facebook-container" {
      default_area = "menupanel";
    };
    "@contain-google" = forcedExtension "google-container" {
      default_area = "menupanel";
    };
  };

  leechblockExtension = {
    # Without private_browsing a private window is a free pass.
    "leechblockng@proginosko.com" = forcedExtension "leechblock-ng" {
      default_area = "menupanel";
      private_browsing = true;
    };
  };

  ublockFilterLists = [
    "user-filters"
    "ublock-filters"
    "ublock-badware"
    "ublock-privacy"
    "ublock-unbreak"
    "ublock-quick-fixes"
    "easylist"
    "easyprivacy"
    "plowe-0"
    "urlhaus-1"
    "adguard-spyware-url"
    "fanboy-cookiemonster"
    "ublock-annoyances"
  ];

  firefoxMimeDefaults = {
    "text/html" = "firefox.desktop";
    "application/xhtml+xml" = "firefox.desktop";
    "x-scheme-handler/http" = "firefox.desktop";
    "x-scheme-handler/https" = "firefox.desktop";
    "x-scheme-handler/about" = "firefox.desktop";
    "x-scheme-handler/unknown" = "firefox.desktop";
  };
in
{
  flake.modules.homeManager.firefox =
    {
      config,
      pkgs,
      options,
      osConfig ? null,
      ...
    }:
    let
      cfg = config.den.firefox;
      hasDesktop = (osConfig.den.desktop.environments or [ ]) != [ ];
      hasBlockSets = cfg.blockSets != [ ];
    in
    {
      key = "den:homeManager.firefox";

      options.den.firefox = {
        profileName = lib.mkOption {
          type = lib.types.str;
          default = config.home.username;
          defaultText = lib.literalExpression "config.home.username";
          description = "Firefox profile name managed by Home Manager and themed by Stylix.";
        };

        blockSets = lib.mkOption {
          type = lib.types.listOf blockSetType;
          default = [ ];
          description = "LeechBlock NG block sets enforced via managed storage; omit to skip LeechBlock.";
        };
      };

      config = lib.mkMerge [
        (lib.mkIf hasDesktop {
          programs.firefox = {
            enable = true;
            package = pkgs.firefox;
            configPath = ".mozilla/firefox";

            policies = basePolicies // {
              ExtensionSettings = defaultExtensions // lib.optionalAttrs hasBlockSets leechblockExtension;

              "3rdparty".Extensions = {
                "uBlock0@raymondhill.net".adminSettings.selectedFilterLists = ublockFilterLists;
              }
              // lib.optionalAttrs hasBlockSets {
                "leechblockng@proginosko.com" = mkLeechblockSettings cfg.blockSets;
              };
            };

            profiles.${cfg.profileName} = {
              id = 0;
              isDefault = true;
              settings = hardenedSettings;
            };
          };

          xdg.mimeApps.defaultApplications = firefoxMimeDefaults;
        })
        (lib.optionalAttrs (options ? stylix) (
          lib.mkIf hasDesktop {
            stylix.targets.firefox = {
              profileNames = [ cfg.profileName ];
              firefoxGnomeTheme.enable = true;
            };
            programs.firefox.profiles.${cfg.profileName}.settings."gnomeTheme.hideSingleTab" = true;
          }
        ))
      ];
    };
}
