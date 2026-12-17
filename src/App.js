import {route,native,ios,origin} from './services/links';
import {Invitation} from './pages/Club';
import React, { useEffect, useState } from 'react';
import './App.css';
import ResetPassword from './pages/ResetPassword';

import { supabase } from './supabaseClient';
import Auth from './Auth';

import { useData } from './hooks/useData';

import PrivacyPolicy from './pages/PrivacyPolicy';
import About from './pages/About';
import Support from './pages/Support';

import Dashboard from './pages/Dashboard';
import Poker from './pages/Poker';
import Calendar from './pages/Calendar';
import Leaderboard from './pages/Leaderboard';
import Friends from './pages/Friends';
import Groups from './pages/Groups';
import Payouts from './pages/Payouts';
import SharedGame from './pages/SharedGame';
import Settings from './pages/Settings';

import AddModal from './components/AddModal';
import { socialWrite,socialRead,device } from './services/social';


/* =========================================
   MAIN NAVIGATION
========================================= */

const NAV = [
  {
    id: 'dashboard',
    icon: 'ti-layout-dashboard',
    label: 'Home',
  },
  {
    id: 'poker',
    icon: 'ti-cards',
    label: 'Sessions',
  },
  {
    id: 'payouts',
    icon: 'ti-cash',
    label: 'Payouts',
  },
  {
    id:'social',label:'Social',icon:'ti-users'
  },{
    id: 'calendar',
    icon: 'ti-calendar',
    label: 'Calendar',
  },
];


/* =========================================
   READ URL
========================================= */

const pathParts = window.location.pathname
  .split('/')
  .filter(Boolean);


/* -----------------------------------------
   PUBLIC GAME RESULT

   Example:
   /game/ABC123
----------------------------------------- */

const isSharedGame =
  pathParts[0] === 'game' &&
  Boolean(pathParts[1]);

const sharedGameCode =
  isSharedGame
    ? pathParts[1]
    : null;


/* -----------------------------------------
   PUBLIC SUPPORT PAGE

   Example:
   /support
----------------------------------------- */

const isSupportPage =
  pathParts[0] === 'support';

  const isPrivacyPage =
  pathParts[0] === 'privacy';


/* -----------------------------------------
   GROUP INVITATION

   Example:
   /join/GROUP_ID
----------------------------------------- */

const sections={feed:'Feed',friends:'Friends',leaderboard:'Rankings',groups:'Groups'};
const firstLink=route(origin+window.location.pathname);
if(firstLink)localStorage.setItem('stacked.pending',JSON.stringify(firstLink));

/* =========================================
   APP
========================================= */

export default function App() {
  const [session, setSession] =
    useState(null);

  const [loading, setLoading] =
    useState(true);

  const [tab, setTab] =
    useState('dashboard');

  const [sectionVisit,visit]=useState(0);
  const [inbox,showInbox]=useState(false);
  const [unread,badge]=useState(0);
  const account=session?.user.id;
  useEffect(()=>{
    let active=true;
    if(!account)return;
    const check=()=>socialRead('me').then(d=>{if(active)badge(d.unread)}).catch(()=>{if(active)badge(0)});
    check();
    const timer=setInterval(check,60000);
    return()=>{active=false;clearInterval(timer)}
  },[account,tab,inbox]);
  const [socialProfileId, setSocialProfileId] = useState(null);

  const [previousTab, setPreviousTab] =
    useState('dashboard');

  const [modalOpen, setModalOpen] =
    useState(false);

  const [editingEntry, setEditingEntry] =
    useState(null);

  const [link,setLink]=useState(()=>JSON.parse(localStorage.getItem('stacked.pending')||'null'));
  const [opened,setOpened]=useState(null);
  const [landing,showLanding]=useState(!ios&&!!firstLink);
  const social=Object.prototype.hasOwnProperty.call(sections,tab);
  const preference='stacked.section.'+session?.user.id;
  useEffect(()=>{if(social&&session)localStorage.setItem(preference,tab)},[social,session,preference,tab]);
  function clearLink(){
    localStorage.removeItem('stacked.pending');
    window.history.replaceState({},'','/');
    setLink(null);
  }
  useEffect(()=>{
    if(!ios)return;
    async function receive(){
      const incoming=route((await native.pending()).url);
      if(incoming){localStorage.setItem('stacked.pending',JSON.stringify(incoming));setLink(incoming)}
    }
    const handle=native.addListener('incoming',receive);
    receive();
    return()=>{handle.then(h=>h.remove())}
  },[]);
  /* =========================================
     DATA
  ========================================= */

  const {
    data,
    addPoker,
    deletePoker,
    editPoker,
  } = useData(session?.user);



  /* =========================================
     AUTH
  ========================================= */

  useEffect(() => {
    supabase.auth
      .getSession()
      .then(({ data }) => {
        setSession(data.session);
        setLoading(false);
      });

    const { data: authListener } =
      supabase.auth.onAuthStateChange(
        (_event, nextSession) => {
          setSession(nextSession);
        }
      );

    return () => {
      authListener.subscription.unsubscribe();
    };
  }, []);


  /* =========================================
     GROUP INVITE
  ========================================= */

  useEffect(()=>{
    if(!session||!link)return;
    if(link.kind==='player')openSocialProfile(link.value);
    else if(link.kind==='social'){showInbox(false);setSocialProfileId(null);setTab(link.value==='rankings'?'leaderboard':link.value)}
    else return;
    clearLink()
  },[session,link]);

  /* =========================================
     MODAL HELPERS
  ========================================= */

  function resetModal() {
    setModalOpen(false);
    setEditingEntry(null);
  }


  async function handleSubmit(entry) {
    const { social, ...cleanEntry } = entry;
    delete cleanEntry.type;
    const saved = editingEntry?.type === 'poker'
      ? await editPoker(editingEntry.id, cleanEntry)
      : await addPoker(cleanEntry);
    if (!saved) return false;
    if (social?.share) {
      try {
        await socialWrite('publish', {
          session_id: String(saved.id),
          session_type: social.session_type,
          caption: social.caption,
          share_profit: social.share_profit,
        });
      } catch (error) {
        alert('Session saved privately. Sharing failed: ' + error.message + '. You can retry in Friends > Share a session.');
      }
    }
    resetModal();
    return true;
  }

  function openSocialProfile(id) {
    showInbox(false);
    setSocialProfileId(id);
    setTab('friends');
  }

  /* =========================================
     LOGOUT
  ========================================= */

  async function handleLogout() {
    const token=localStorage.getItem('stacked.device');
    if(token)try{await device(token,false);localStorage.removeItem('stacked.device')}catch{window.alert('Could not unregister push. Disable notifications in iOS Settings on shared devices.')}
    await supabase.auth.signOut();

    resetModal();

    setSocialProfileId(null);
    setTab('dashboard');
  }


  /* =========================================
     REFRESH SESSION
  ========================================= */

  async function refreshSession() {
    const {
      data: {
        session: nextSession,
      },
    } = await supabase.auth.getSession();

    setSession(nextSession);
  }


  /* =========================================
     SETTINGS NAVIGATION
  ========================================= */

  function openSettings() {
    if (
      ![
        'settings',
        'privacy',
        'about',
      ].includes(tab)
    ) {
      setPreviousTab(tab);
    }

    setTab('settings');
  }


  function closeSettings() {
    setTab(
      previousTab || 'dashboard'
    );
  }


  /* =========================================
     UTILITY PAGE CHECK
  ========================================= */

  const isUtilityPage = [
    'settings',
    'privacy',
    'about',
  ].includes(tab);

  const isResetPasswordPage =
  pathParts[0] === 'reset-password';


  /* =========================================
     PUBLIC SUPPORT PAGE
  ========================================= */

  /*
    This goes BEFORE login checks so Apple
    and users can open /support without
    having a Stacked account.
  */

  if (isSupportPage) {
    return <Support />;
  }

  if (isPrivacyPage) {
  return <PrivacyPolicy />;
}

if (isResetPasswordPage) {
  return <ResetPassword />;
}



  /* =========================================
     PUBLIC SHARED GAME
  ========================================= */

  if (isSharedGame) {
    return (
      <SharedGame
        shareCode={sharedGameCode}
      />
    );
  }


  /* =========================================
     INITIAL LOADING
  ========================================= */

  if (loading) {
    return (
      <div className="app-loading">
        Loading...
      </div>
    );
  }


  /* =========================================
     NOT LOGGED IN
  ========================================= */

  if(link&&['invite','join'].includes(link.kind)){
    if(landing&&!session)return <div className="page club social-card"><h1>Join a group on Stacked</h1>
      <p>Track poker nights and compare results with your group.</p>
      {process.env.REACT_APP_STORE_URL&&<a href={process.env.REACT_APP_STORE_URL}>Download on the App Store</a>}
      <p>After installation, reopen the original message and tap the link again. Or ask the owner for a code and use Social → Groups → Join Group.</p>
      <button className="submit-btn" onClick={()=>showLanding(false)}>Continue on web</button>
      <button onClick={clearLink}>Decline</button></div>;
    if(session)return <Invitation key={link.value+session.user.id} link={link} done={id=>{clearLink();setOpened(id);setTab('groups')}}/>;
  }
  if(!session)return <Auth/>;

  /* =========================================
     MAIN APP
  ========================================= */

  return (
    <div className="app-shell">


      {/* =====================================
          TOP BAR
      ===================================== */}

      {!isUtilityPage && (
        <div className="top-bar">
          <div className="app-title">
            <img
              src="/stacked.png"
              alt="Stacked logo"
              className="nav-logo"
            />

            <span>
              Stacked
            </span>
          </div>

          {tab==='dashboard' && !modalOpen && (
            <button className="fab home-add" aria-label="Add poker session" onClick={() => {
              setEditingEntry(null);
              setModalOpen(true);
            }}><i className="ti ti-plus" aria-hidden="true"/></button>
          )}
          <button style={{marginLeft:tab==='dashboard'?'0':'auto'}} className="social-icon" aria-label={'Inbox, '+unread+' unread'} onClick={()=>{visit(n=>n+1);showInbox(true);setSocialProfileId(null);setTab('friends')}}>
            <i className="ti ti-bell"/>{unread>0&&<span className="social-dot"/>}
          </button>
          <button
            className="settings-btn"
            type="button"
            onClick={openSettings}
            aria-label="Open settings"
          >
            <i
              className="ti ti-settings"
              aria-hidden="true"
            />
          </button>
        </div>
      )}


      {/* =====================================
          PAGE CONTENT
      ===================================== */}

      <main className="main" key={session.user.id}>
        {social&&<nav className="segments" aria-label="Social">{Object.entries(sections).map(([id,label])=>
          <button key={id} aria-pressed={tab===id} onClick={()=>{visit(n=>n+1);showInbox(false);setSocialProfileId(null);setOpened(null);setTab(id)}}>{label}</button>)}</nav>}


        {/* DASHBOARD */}

        {tab === 'dashboard' && (
          <Dashboard user={session.user}
            data={data}
          />
        )}


        {/* POKER */}

        {tab === 'poker' && (
          <Poker
            data={data.poker}
            onDelete={deletePoker}
            onEdit={(pokerSession) => {
              setEditingEntry({
                ...pokerSession,
                type: 'poker',
              });

              setModalOpen(true);
            }}
          />
        )}


        {/* PAYOUTS */}

        {tab === 'payouts' && (
          <Payouts
            user={session.user}
          />
        )}


        {/* LEADERBOARD */}

        {tab === 'leaderboard' && (
          <Leaderboard
            user={session.user}
            onProfile={openSocialProfile}
          />
        )}


        {/* FRIENDS */}

        {(tab === 'friends'||tab==='feed') && (
          <Friends
            key={sectionVisit+':'+tab+':'+inbox+':'+(socialProfileId||'')} initialView={inbox?'notifications':tab==='friends'?'search':'feed'}
            user={session.user}
            sessions={data.poker}
            initialProfile={socialProfileId}
            goGroup={id=>{setOpened(id);showInbox(false);setTab('groups')}}
          />
        )}


        {/* GROUPS */}

        {tab === 'groups' && (
          <Groups sessions={data.poker} key={sectionVisit} initialGroup={opened} open={openSocialProfile}
            user={session.user}
          />
        )}


        {/* CALENDAR */}

        {tab === 'calendar' && (
          <Calendar user={session.user}
            poker={data.poker}
          />
        )}


        {/* SETTINGS */}

        {tab === 'settings' && (
          <Settings
            user={session.user}
            onBack={closeSettings}
            onLogout={handleLogout}
            onUsernameUpdated={
              refreshSession
            }
            onPrivacy={() =>
              setTab('privacy')
            }
            onAbout={() =>
              setTab('about')
            }
          />
        )}


        {/* PRIVACY */}

        {tab === 'privacy' && (
          <PrivacyPolicy
            onBack={() =>
              setTab('settings')
            }
          />
        )}


        {/* ABOUT */}

        {tab === 'about' && (
          <About
            onBack={() =>
              setTab('settings')
            }
          />
        )}
      </main>


      {/* =====================================
          FLOATING ADD BUTTON
      ===================================== */}

      {!modalOpen && !social && tab!=='dashboard' && tab!=='payouts' &&
        !isUtilityPage && (
          <div className="fab-stack">
            <button
              className="fab"
              type="button"
              onClick={() => {
                setEditingEntry(null);

                setModalOpen(true);
              }}
              aria-label="Add poker session"
            >
              <i
                className="ti ti-plus"
                aria-hidden="true"
              />
            </button>
          </div>
        )}


      {/* =====================================
          BOTTOM NAVIGATION
      ===================================== */}

      {!isUtilityPage && (
        <nav
          className="bottom-nav"
          aria-label="Main navigation"
        >
          {NAV.map((n) => (
            <button
              key={n.id}
              className={`nav-btn${
                (tab===n.id||(social&&n.id==='social'))
                  ? ' active'
                  : ''
              }`}
              type="button"
              onClick={() => {
                if(n.id==='social'){
                  visit(n=>n+1);showInbox(false);setSocialProfileId(null);setOpened(null);
                  const last=localStorage.getItem(preference);
                  setTab(Object.prototype.hasOwnProperty.call(sections,last)?last:'feed');return;
                }
                setTab(n.id);
              }}
              aria-current={
                (tab===n.id||(social&&n.id==='social'))
                  ? 'page'
                  : undefined
              }
            >
              <i
                className={`ti ${n.icon}`}
                aria-hidden="true"
              />

              <span>
                {n.label}
              </span>
            </button>
          ))}
        </nav>
      )}


      {/* =====================================
          ADD / EDIT SESSION MODAL
      ===================================== */}

      {modalOpen && (
        <AddModal
          user={session.user}
          initialBet={editingEntry}
          onSubmit={handleSubmit}
          onClose={resetModal}
        />
      )}
    </div>
  );
}