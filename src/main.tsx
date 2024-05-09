import ReactDOM from 'react-dom/client'
import { BrowserRouter as Router } from 'react-router-dom';
import { Provider } from 'react-redux';
import { store } from './store/store';
import {Header} from './components/Header'
import {Footer} from './components/Footer'
import {Home} from './Pages/Home'




ReactDOM.createRoot(document.getElementById('root')!).render(
    <Provider store={store}> 
      <Router>
        <Header/>
          <Home/>
        <Footer/>
      </Router>
    </Provider>
)
