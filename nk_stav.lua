-- What the plugin remembers until KOReader is closed. The file browser and the reader have each its own plugin object,
-- this table is common to both.
return {
    quota = nil,         -- { active, limit, works } of the chosen library, see Katalog:loanQuota
    pending = {},        -- loans the library has made and Palmknihy does not list yet, see nk_vypozicky.match
    pages = {},          -- pages of books at Palmknihy: description and formats
    loans_known = false, -- the stored loans are those of today
    synced = false,      -- the download at the start has been tried
    resume = nil,        -- the rest of a download cut off by the network
}
